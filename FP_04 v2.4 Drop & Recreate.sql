/* =====================================================================================
   FP - FNB Petrol Statement  |  FP_04  v2.4  DROP & RECREATE
   All data comes from the two main tables:
       dbo.Petrol_Statements   (header : one row per account per statement)
       dbo.[Petrol Details]    (lines  : fuel / oil / toll / bank charge transactions)
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm  - run the WHOLE file (F5, nothing highlighted).
            Safe to re-run. No table data is changed.
            [Private] / [Private Amount] columns are only added if missing.
   CHECKS : run FP_04_Checks_v2.2.sql afterwards, one block at a time.

   ORDER
     0   Pre-check + private columns
     1   SAVE permissions (GRANT/DENY) on every object below + list objects that depend on them
     2   DROP  procs -> views -> scalar functions -> inline functions
     3   CREATE inline functions -> scalar functions -> views -> procs
     4   RE-APPLY saved permissions + refresh other views that use these objects
     5   Summary (object list + permissions re-applied)

   v2.4 FIX (from the v2.3 run)
     - Msg 468 collation conflict: system catalog names (Latin1_General_CI_AS_KS_WS) vs
       database / tempdb text (SQL_Latin1_General_CP1_CI_AS). Every text column in the
       temp / backup tables and every comparison with sys.* names now uses
       COLLATE DATABASE_DEFAULT.

   v2.3 FIXES (from the v2.2 run)
     - Msg 1046 at the PRINT in section 1 (subquery inside PRINT) - fixed with a variable.
       That error stopped section 1, so the #temp tables were never created (Msg 208 later).
     - Permissions are now saved to a PERMANENT table dbo.FP_PermBackup, so they survive a
       dropped connection or a re-run in a new window.
     - Section 2 will NOT drop anything unless section 1 completed.
     - Summary no longer depends on #temp tables.

   OBJECTS
     Inline fns  FP_tf_001_ParseDate, FP_tf_002_AccountKey, FP_tf_003_NameKey, FP_tf_004_ToMoney
     Scalar fns  FP_fn_001_ParseMonth, FP_fn_002_AccountKey, FP_fn_003_ParseDate,
                 FP_fn_004_NameKey, FP_fn_005_ToMoney
     Views       FP_vw_000_Statements, FP_vw_000_PetrolLines,
                 FP_vw_002_StatementMonthly, FP_vw_001_ClaimMonthly
     Procs       FP_usp_001_LastMonthUsage, FP_usp_002_SetLinePrivate
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

/* =====================================================================================
   0. PRE-CHECK
   ===================================================================================== */
IF OBJECT_ID(N'dbo.Petrol_Statements', N'U') IS NULL OR OBJECT_ID(N'dbo.[Petrol Details]', N'U') IS NULL
BEGIN
    RAISERROR(N'FP_04: dbo.Petrol_Statements and/or dbo.[Petrol Details] not found in this database. Connect to az-san-data-ecm and run again. Script stopped.', 16, 1) WITH NOWAIT;
    SET NOEXEC ON;
END
ELSE
    PRINT N'FP_04: both main tables found in ' + DB_NAME();
GO

/* 0b. Private expense columns (added once) */
IF COL_LENGTH(N'dbo.[Petrol Details]', N'Private') IS NULL
BEGIN
    ALTER TABLE dbo.[Petrol Details]
        ADD [Private] BIT NOT NULL CONSTRAINT DF_PetrolDetails_Private DEFAULT (0);
    PRINT N'FP_04: column [Private] added to dbo.[Petrol Details]';
END
ELSE PRINT N'FP_04: column [Private] already exists';

IF COL_LENGTH(N'dbo.[Petrol Details]', N'Private Amount') IS NULL
BEGIN
    ALTER TABLE dbo.[Petrol Details] ADD [Private Amount] DECIMAL(18,2) NULL;
    PRINT N'FP_04: column [Private Amount] added to dbo.[Petrol Details]';
END
ELSE PRINT N'FP_04: column [Private Amount] already exists';
GO

/* =====================================================================================
   1. SAVE PERMISSIONS + DEPENDENTS
      Permissions -> dbo.FP_PermBackup (permanent, kept across runs / sessions)
   ===================================================================================== */
IF OBJECT_ID(N'dbo.FP_PermBackup', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.FP_PermBackup
    (
        BackupId       INT IDENTITY(1,1) PRIMARY KEY,
        SavedAt        DATETIME2(0)  NOT NULL CONSTRAINT DF_FP_PermBackup_SavedAt DEFAULT (SYSDATETIME()),
        ObjName        NVARCHAR(128) COLLATE DATABASE_DEFAULT NOT NULL,
        PermissionName NVARCHAR(128) COLLATE DATABASE_DEFAULT NOT NULL,
        StateDesc      NVARCHAR(60)  COLLATE DATABASE_DEFAULT NOT NULL,
        Grantee        NVARCHAR(128) COLLATE DATABASE_DEFAULT NOT NULL
    );
    PRINT N'FP_04: table dbo.FP_PermBackup created.';
END
GO

IF OBJECT_ID(N'tempdb..#FP_Objects') IS NOT NULL DROP TABLE #FP_Objects;
IF OBJECT_ID(N'tempdb..#FP_Deps')    IS NOT NULL DROP TABLE #FP_Deps;

CREATE TABLE #FP_Objects (ObjName NVARCHAR(128) COLLATE DATABASE_DEFAULT PRIMARY KEY, DropOrder INT NOT NULL, DropType NVARCHAR(20) COLLATE DATABASE_DEFAULT NOT NULL);
INSERT #FP_Objects (ObjName, DropOrder, DropType) VALUES
    (N'FP_usp_001_LastMonthUsage',  1, N'PROCEDURE'),
    (N'FP_usp_002_SetLinePrivate',  2, N'PROCEDURE'),
    (N'FP_vw_001_ClaimMonthly',     3, N'VIEW'),
    (N'FP_vw_002_StatementMonthly', 4, N'VIEW'),
    (N'FP_vw_000_PetrolLines',      5, N'VIEW'),
    (N'FP_vw_000_Statements',       6, N'VIEW'),
    (N'FP_fn_001_ParseMonth',       7, N'FUNCTION'),
    (N'FP_fn_002_AccountKey',       8, N'FUNCTION'),
    (N'FP_fn_003_ParseDate',        9, N'FUNCTION'),
    (N'FP_fn_004_NameKey',         10, N'FUNCTION'),
    (N'FP_fn_005_ToMoney',         11, N'FUNCTION'),
    (N'FP_tf_001_ParseDate',       12, N'FUNCTION'),
    (N'FP_tf_002_AccountKey',      13, N'FUNCTION'),
    (N'FP_tf_003_NameKey',         14, N'FUNCTION'),
    (N'FP_tf_004_ToMoney',         15, N'FUNCTION');

/* 1.1 object-level GRANT / DENY (e.g. EXECUTE for the Laserfiche service account) - new ones only */
INSERT dbo.FP_PermBackup (ObjName, PermissionName, StateDesc, Grantee)
SELECT o.name COLLATE DATABASE_DEFAULT, p.permission_name COLLATE DATABASE_DEFAULT, p.state_desc COLLATE DATABASE_DEFAULT, dp.name COLLATE DATABASE_DEFAULT
FROM sys.database_permissions AS p
JOIN sys.objects AS o              ON o.object_id = p.major_id
JOIN sys.database_principals AS dp ON dp.principal_id = p.grantee_principal_id
JOIN #FP_Objects AS f              ON f.ObjName = o.name COLLATE DATABASE_DEFAULT
WHERE p.class = 1 AND p.minor_id = 0 AND o.schema_id = SCHEMA_ID(N'dbo')
  AND NOT EXISTS (SELECT 1 FROM dbo.FP_PermBackup AS b
                  WHERE b.ObjName = o.name COLLATE DATABASE_DEFAULT
                    AND b.PermissionName = p.permission_name COLLATE DATABASE_DEFAULT
                    AND b.StateDesc = p.state_desc COLLATE DATABASE_DEFAULT
                    AND b.Grantee = dp.name COLLATE DATABASE_DEFAULT);

DECLARE @pc INT = @@ROWCOUNT;
DECLARE @pt INT = (SELECT COUNT(*) FROM dbo.FP_PermBackup);
PRINT N'FP_04: saved ' + CAST(@pc AS NVARCHAR(10)) + N' new permission(s); '
    + CAST(@pt AS NVARCHAR(10)) + N' in dbo.FP_PermBackup in total.';

/* 1.2 OTHER objects (not in the list) that use these objects - refreshed / reported at the end */
CREATE TABLE #FP_Deps (DepName NVARCHAR(128) COLLATE DATABASE_DEFAULT, DepType NVARCHAR(60) COLLATE DATABASE_DEFAULT, UsesObject NVARCHAR(128) COLLATE DATABASE_DEFAULT, IsSchemaBound BIT);
INSERT #FP_Deps (DepName, DepType, UsesObject, IsSchemaBound)
SELECT DISTINCT r.name COLLATE DATABASE_DEFAULT, r.type_desc COLLATE DATABASE_DEFAULT, d.referenced_entity_name COLLATE DATABASE_DEFAULT, d.is_schema_bound_reference
FROM sys.sql_expression_dependencies AS d
JOIN sys.objects AS r ON r.object_id = d.referencing_id
JOIN #FP_Objects AS f ON f.ObjName = d.referenced_entity_name COLLATE DATABASE_DEFAULT
WHERE r.name COLLATE DATABASE_DEFAULT NOT IN (SELECT ObjName FROM #FP_Objects);

/* a SCHEMABINDING object outside this list would block the DROP - stop before dropping anything */
IF EXISTS (SELECT 1 FROM #FP_Deps WHERE IsSchemaBound = 1)
BEGIN
    SELECT BlockingObject = DepName, DepType, UsesObject FROM #FP_Deps WHERE IsSchemaBound = 1;
    RAISERROR(N'FP_04: other SCHEMABINDING objects use these objects (see grid). Nothing was dropped. Script stopped.', 16, 1) WITH NOWAIT;
    SET NOEXEC ON;
END
ELSE
BEGIN
    DECLARE @dc INT = (SELECT COUNT(DISTINCT DepName) FROM #FP_Deps);
    PRINT N'FP_04: ' + CAST(@dc AS NVARCHAR(10))
        + N' other object(s) use these objects - they will be refreshed after the rebuild.';
    PRINT N'FP_04: SECTION 1 OK';
END
GO

/* =====================================================================================
   2. DROP  (procs -> views -> scalar fns -> inline fns)
   ===================================================================================== */
IF OBJECT_ID(N'tempdb..#FP_Objects') IS NULL OR OBJECT_ID(N'tempdb..#FP_Deps') IS NULL
   OR OBJECT_ID(N'dbo.FP_PermBackup', N'U') IS NULL
BEGIN
    RAISERROR(N'FP_04: section 1 did not complete - NOTHING was dropped. Send me the Messages tab. Script stopped.', 16, 1) WITH NOWAIT;
    SET NOEXEC ON;
END
GO

DROP PROCEDURE IF EXISTS dbo.FP_usp_001_LastMonthUsage;
DROP PROCEDURE IF EXISTS dbo.FP_usp_002_SetLinePrivate;
DROP VIEW      IF EXISTS dbo.FP_vw_001_ClaimMonthly;
DROP VIEW      IF EXISTS dbo.FP_vw_002_StatementMonthly;
DROP VIEW      IF EXISTS dbo.FP_vw_000_PetrolLines;
DROP VIEW      IF EXISTS dbo.FP_vw_000_Statements;
DROP FUNCTION  IF EXISTS dbo.FP_fn_001_ParseMonth;
DROP FUNCTION  IF EXISTS dbo.FP_fn_002_AccountKey;
DROP FUNCTION  IF EXISTS dbo.FP_fn_003_ParseDate;
DROP FUNCTION  IF EXISTS dbo.FP_fn_004_NameKey;
DROP FUNCTION  IF EXISTS dbo.FP_fn_005_ToMoney;
DROP FUNCTION  IF EXISTS dbo.FP_tf_001_ParseDate;
DROP FUNCTION  IF EXISTS dbo.FP_tf_002_AccountKey;
DROP FUNCTION  IF EXISTS dbo.FP_tf_003_NameKey;
DROP FUNCTION  IF EXISTS dbo.FP_tf_004_ToMoney;
PRINT N'FP_04: old procs, views and functions dropped.';
GO

/* =====================================================================================
   3a. INLINE TABLE FUNCTIONS (used by the views - expanded into the plan, no per-row calls)
   ===================================================================================== */

/* Text -> DATE. 2026-10-15 | 2026/10/15 | 15/10/2026 | 15-10-2026 | 20261015 |
   Excel serial 46288 | "October 2026" / "Oct 2026" / "Oct-2026" (language independent) */
CREATE FUNCTION dbo.FP_tf_001_ParseDate (@s NVARCHAR(50))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT D = CASE WHEN a.x = N'' THEN NULL ELSE COALESCE(
               TRY_CONVERT(DATE, LEFT(a.x, 10), 23),
               TRY_CONVERT(DATE, LEFT(a.x, 10), 111),
               TRY_CONVERT(DATE, LEFT(a.x, 10), 103),
               TRY_CONVERT(DATE, LEFT(a.x, 10), 105),
               CASE WHEN LEN(a.x) = 5 AND a.x NOT LIKE N'%[^0-9]%'
                    THEN DATEADD(DAY, TRY_CONVERT(INT, a.x), CAST('1899-12-30' AS DATE)) END,
               CASE WHEN LEN(a.x) = 8 AND a.x NOT LIKE N'%[^0-9]%'
                    THEN TRY_CONVERT(DATE, a.x, 112) END,
               CASE WHEN a.x LIKE N'[A-Za-z]%' AND a.x LIKE N'%[12][0-9][0-9][0-9]'
                     AND q.p > 0 AND (q.p - 1) % 3 = 0 AND q.y BETWEEN 1990 AND 2100
                     AND (q.rest = N'' OR CHARINDEX(N' ', q.rest) = 0)
                    THEN DATEFROMPARTS(q.y, (q.p + 2) / 3, 1) END,
               TRY_CONVERT(DATE, a.x),
               TRY_CONVERT(DATE, N'1 ' + a.x)) END
FROM (SELECT x = LTRIM(RTRIM(REPLACE(ISNULL(@s, N''), NCHAR(160), N' ')))) AS a
CROSS APPLY (SELECT p    = CHARINDEX(UPPER(LEFT(a.x, 3)), N'JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC'),
                    y    = TRY_CONVERT(INT, RIGHT(a.x, 4)),
                    rest = LTRIM(RTRIM(REPLACE(SUBSTRING(a.x, CHARINDEX(N' ', a.x + N' '), 50), N'-', N' ')))) AS q;
GO

/* Account match key: "0012-3456 789" -> "123456789" */
CREATE FUNCTION dbo.FP_tf_002_AccountKey (@s NVARCHAR(100))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT K = CAST(LEFT(SUBSTRING(a.x, PATINDEX(N'%[^0]%', a.x + N'.'), 100), 50) AS NVARCHAR(50))
FROM (SELECT x = REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(UPPER(LTRIM(RTRIM(ISNULL(@s, N'')))),
                     N' ', N''), N'-', N''), NCHAR(160), N''), N'.', N''), N'/', N'')) AS a;
GO

/* Name match key: "  august   frauenstein " -> "AUGUST FRAUENSTEIN" */
CREATE FUNCTION dbo.FP_tf_003_NameKey (@s NVARCHAR(200))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT K = CAST(REPLACE(REPLACE(REPLACE(REPLACE(
               UPPER(LTRIM(RTRIM(REPLACE(ISNULL(@s, N''), NCHAR(160), N' ')))),
               N'    ', N' '), N'   ', N' '), N'  ', N' '), N'  ', N' ') AS NVARCHAR(200));
GO

/* Text amount -> DECIMAL(18,2). "R 1 234.50" | "1,234.50" | "123,45" | "(12.00)" */
CREATE FUNCTION dbo.FP_tf_004_ToMoney (@s NVARCHAR(100))
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
SELECT V = CAST(CASE WHEN b.neg = 1 THEN -c.v ELSE c.v END AS DECIMAL(18,2))
FROM (SELECT x = REPLACE(REPLACE(REPLACE(UPPER(LTRIM(RTRIM(ISNULL(@s, N'')))), N'R', N''), N' ', N''), NCHAR(160), N'')) AS a
CROSS APPLY (SELECT neg = CASE WHEN a.x LIKE N'(%)' THEN 1 ELSE 0 END,
                    y   = REPLACE(REPLACE(a.x, N'(', N''), N')', N'')) AS b
CROSS APPLY (SELECT z = CASE WHEN CHARINDEX(N'.', b.y) > 0 THEN REPLACE(b.y, N',', N'')
                             ELSE REPLACE(b.y, N',', N'.') END) AS z
CROSS APPLY (SELECT v = CASE WHEN z.z = N'' THEN NULL
                             ELSE COALESCE(TRY_CONVERT(DECIMAL(18,2), z.z),
                                           TRY_CONVERT(DECIMAL(18,2), TRY_CONVERT(FLOAT, z.z))) END) AS c;
GO

/* =====================================================================================
   3b. SCALAR WRAPPERS - same names as before (for other procs / objects that use them)
   ===================================================================================== */
CREATE FUNCTION dbo.FP_fn_003_ParseDate (@s NVARCHAR(50))
RETURNS DATE
AS
BEGIN
    RETURN (SELECT D FROM dbo.FP_tf_001_ParseDate(@s));
END
GO

CREATE FUNCTION dbo.FP_fn_001_ParseMonth (@s NVARCHAR(50))
RETURNS DATE
AS
BEGIN
    DECLARE @d DATE = (SELECT D FROM dbo.FP_tf_001_ParseDate(@s));
    RETURN CASE WHEN @d IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(@d), MONTH(@d), 1) END;
END
GO

CREATE FUNCTION dbo.FP_fn_002_AccountKey (@s NVARCHAR(100))
RETURNS NVARCHAR(50)
AS
BEGIN
    RETURN (SELECT K FROM dbo.FP_tf_002_AccountKey(@s));
END
GO

CREATE FUNCTION dbo.FP_fn_004_NameKey (@s NVARCHAR(200))
RETURNS NVARCHAR(200)
AS
BEGIN
    RETURN (SELECT K FROM dbo.FP_tf_003_NameKey(@s));
END
GO

CREATE FUNCTION dbo.FP_fn_005_ToMoney (@s NVARCHAR(100))
RETURNS DECIMAL(18,2)
AS
BEGIN
    RETURN (SELECT V FROM dbo.FP_tf_004_ToMoney(@s));
END
GO

/* =====================================================================================
   3c. BASE VIEWS - the only objects that read the two main tables
   ===================================================================================== */

/* Statement headers (dbo.Petrol_Statements) */
CREATE VIEW dbo.FP_vw_000_Statements
AS
SELECT
    StatementId      = s.StatementId,
    AccountHolder    = LTRIM(RTRIM(ISNULL(s.AccountHolder, N''))),
    HolderKey        = nk.K,
    AccountNumber    = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), s.AccountNumber), N''))),
    AccountKey       = ak.K,
    StatementDateRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), s.StatementDate), N''))),
    StatementDate    = pd.D,
    StatementMonth   = CASE WHEN pd.D IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(pd.D), MONTH(pd.D), 1) END,
    StatementValue   = CAST(ISNULL(s.StatementValue, 0) AS DECIMAL(18,2)),
    SQLValue         = CAST(ISNULL(s.SQLValue, 0)       AS DECIMAL(18,2)),
    BankCharges      = CAST(ISNULL(s.BankCharges, 0)    AS DECIMAL(18,2))
FROM dbo.Petrol_Statements AS s
CROSS APPLY dbo.FP_tf_003_NameKey(CONVERT(NVARCHAR(200), s.AccountHolder))   AS nk
CROSS APPLY dbo.FP_tf_002_AccountKey(CONVERT(NVARCHAR(100), s.AccountNumber)) AS ak
CROSS APPLY dbo.FP_tf_001_ParseDate(CONVERT(NVARCHAR(50), s.StatementDate))   AS pd;
GO

/* Transaction lines (dbo.[Petrol Details]) matched to their statement header.
   Match: same statement month AND same account key; when the line has no account
   number: card holder name = AccountHolder. Latest StatementId wins. */
CREATE VIEW dbo.FP_vw_000_PetrolLines
AS
WITH SA AS   -- header per account + month
(
    SELECT AccountKey, StatementMonth, StatementId = MAX(StatementId)
    FROM dbo.FP_vw_000_Statements
    WHERE AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
),
SN AS        -- header per holder name + month
(
    SELECT HolderKey, StatementMonth, StatementId = MAX(StatementId)
    FROM dbo.FP_vw_000_Statements
    WHERE HolderKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY HolderKey, StatementMonth
)
SELECT
    LineUID          = d.[UID],
    CardHolder       = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Name]), N''))),
    AccountNumber    = COALESCE(NULLIF(a.AccRaw, N''), h.AccountNumber, N''),
    AccountKey       = COALESCE(NULLIF(ak.K, N''), h.AccountKey, N''),
    StatementId      = h.StatementId,
    AccountHolder    = COALESCE(h.AccountHolder, LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Name]), N'')))),
    StatementDateRaw = a.StmtRaw,
    HeaderStatementDate = ISNULL(h.StatementDateRaw, N''),
    StatementMonth   = m.StatementMonth,
    TxnDate          = td.D,
    TxnDay           = ISNULL(DATENAME(WEEKDAY, td.D), LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Date of Transaction]), N'')))),
    Location         = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))),
    TransactionType  = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N''))),
    FuelType         = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N''))),
    SortValue        = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N''))),
    Category         = c.Category,
    Amount           = ISNULL(v.Amount, 0),
    VAT              = ISNULL(v.VAT, 0),
    BankChargeLine   = ISNULL(v.BankCharge, 0),
    Litres           = ISNULL(v.Litres, 0),
    Mileage          = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Mileage]), N''))),
    ProcessedRaw     = f.P,
    ClaimRaw         = f.C,
    IsClaimed        = CASE WHEN f.PYes = 1 OR f.CYes = 1 OR f.CRef <> N'' THEN 1 ELSE 0 END,
    ClaimRef         = f.CRef,
    PrivateFlag      = pv.PFlag,
    PrivateAmount    = pv.PAmt,
    BusinessAmount   = ISNULL(v.Amount, 0) - pv.PAmt,
    IsPrivate        = CASE WHEN pv.PAmt <> 0 THEN 1 ELSE 0 END,
    MatchType        = CASE WHEN h.StatementId IS NULL THEN N'None'
                            WHEN ak.K <> N''        THEN N'Account'
                            ELSE N'Name' END
FROM dbo.[Petrol Details] AS d
CROSS APPLY (SELECT AccRaw  = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Account Number]), N''))),
                    StmtRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Statement Date]), N'')))) AS a
CROSS APPLY dbo.FP_tf_002_AccountKey(CONVERT(NVARCHAR(100), d.[Account Number])) AS ak
CROSS APPLY dbo.FP_tf_003_NameKey(CONVERT(NVARCHAR(200), d.[Name]))              AS nk
CROSS APPLY dbo.FP_tf_001_ParseDate(CONVERT(NVARCHAR(50), d.[Date]))             AS td
CROSS APPLY dbo.FP_tf_001_ParseDate(a.StmtRaw)                                   AS sd
CROSS APPLY (SELECT StatementMonth = CASE WHEN sd.D IS NOT NULL THEN DATEFROMPARTS(YEAR(sd.D), MONTH(sd.D), 1)
                                          WHEN td.D IS NOT NULL THEN DATEFROMPARTS(YEAR(td.D), MONTH(td.D), 1) END) AS m
LEFT JOIN SA AS sa
       ON ak.K <> N''
      AND sa.AccountKey = ak.K
      AND sa.StatementMonth = m.StatementMonth
LEFT JOIN SN AS sn
       ON ak.K = N''
      AND nk.K <> N''
      AND sn.HolderKey = nk.K
      AND sn.StatementMonth = m.StatementMonth
LEFT JOIN dbo.FP_vw_000_Statements AS h
       ON h.StatementId = COALESCE(sa.StatementId, sn.StatementId)
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Amount]))       AS mA
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[VAT]))          AS mV
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Bank Charges])) AS mB
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Litres]))       AS mL
CROSS APPLY (SELECT Amount     = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Amount]),       mA.V),
                    VAT        = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[VAT]),          mV.V),
                    BankCharge = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Bank Charges]), mB.V),
                    Litres     = COALESCE(TRY_CONVERT(DECIMAL(18,3), d.[Litres]),       mL.V)) AS v
CROSS APPLY (SELECT so = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N'')))),
                    tt = UPPER(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N'') + N'|' + ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N'')),
                    lo = UPPER(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))) AS t
CROSS APPLY (SELECT Category = CASE
                    /* 1) explicit group in [Sort] */
                    WHEN t.so IN (N'FUEL', N'PETROL', N'DIESEL')                    THEN N'FUEL'
                    WHEN t.so IN (N'OIL', N'OILS', N'LUBRICANTS')                   THEN N'OIL'
                    WHEN t.so IN (N'TOLL', N'TOLLS', N'TOLLGATE', N'TOLL GATE')     THEN N'TOLL'
                    WHEN t.so LIKE N'%BANK%' OR t.so LIKE N'%CHARGE%'               THEN N'BANK'
                    /* 2) fall back to Transaction Type / Fuel Type / Location text */
                    WHEN t.tt LIKE N'%TOLL%' OR t.lo LIKE N'%TOLL%'                 THEN N'TOLL'
                    WHEN t.tt LIKE N'%BANK%' OR t.tt LIKE N'%CHARGE%' OR t.tt LIKE N'%FEE%' THEN N'BANK'
                    WHEN t.tt LIKE N'%OIL%'  OR t.tt LIKE N'%LUBRI%'                THEN N'OIL'
                    WHEN t.tt LIKE N'%FUEL%' OR t.tt LIKE N'%PETROL%' OR t.tt LIKE N'%DIESEL%'
                      OR t.tt LIKE N'%UNLEAD%' OR ISNULL(v.Litres, 0) > 0           THEN N'FUEL'
                    ELSE N'OTHER' END) AS c
CROSS APPLY (SELECT P = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Processed]), N'')))),
                    C = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Claim]), N'')))) AS f0
CROSS APPLY (SELECT P    = f0.P,
                    C    = f0.C,
                    PYes = CASE WHEN f0.P IN (N'1', N'Y', N'YES', N'TRUE', N'PROCESSED', N'CLAIMED', N'SUBMITTED',
                                              N'APPROVED', N'DONE', N'COMPLETE', N'COMPLETED') THEN 1 ELSE 0 END,
                    CYes = CASE WHEN UPPER(f0.C) IN (N'1', N'Y', N'YES', N'TRUE', N'CLAIMED', N'SUBMITTED', N'APPROVED') THEN 1 ELSE 0 END,
                    CRef = CASE WHEN UPPER(f0.C) IN (N'', N'0', N'N', N'NO', N'FALSE', N'NULL', N'PENDING', N'NEW',
                                                     N'1', N'Y', N'YES', N'TRUE', N'CLAIMED', N'SUBMITTED', N'APPROVED')
                                THEN N'' ELSE f0.C END) AS f
/* Private: [Private Amount] when filled (part-private), else the full Amount when [Private] = 1 */
CROSS APPLY (SELECT PFlag = CASE WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN 1 ELSE 0 END,
                    PAmt  = CAST(CASE WHEN d.[Private Amount] IS NOT NULL THEN d.[Private Amount]
                                      WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN ISNULL(v.Amount, 0)
                                      ELSE 0 END AS DECIMAL(18,2))) AS pv;
GO

/* =====================================================================================
   3d. MONTHLY VIEWS
   ===================================================================================== */

/* One row per account per month - header + ALL lines */
CREATE VIEW dbo.FP_vw_002_StatementMonthly
AS
WITH L AS
(
    SELECT
        AccountKey, StatementMonth,
        AccountNumber     = MAX(AccountNumber),
        CardHolder        = MAX(CardHolder),
        LineStatementDate = MAX(StatementDateRaw),
        PetrolTotal     = SUM(CASE WHEN Category = N'FUEL'  THEN Amount ELSE 0 END),
        OilTotal        = SUM(CASE WHEN Category = N'OIL'   THEN Amount ELSE 0 END),
        TollTotal       = SUM(CASE WHEN Category = N'TOLL'  THEN Amount ELSE 0 END),
        OtherTotal      = SUM(CASE WHEN Category = N'OTHER' THEN Amount ELSE 0 END),
        PrivateTotal    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN PrivateAmount ELSE 0 END),
        PrivatePetrol   = SUM(CASE WHEN Category = N'FUEL' THEN PrivateAmount ELSE 0 END),
        PrivateOil      = SUM(CASE WHEN Category = N'OIL'  THEN PrivateAmount ELSE 0 END),
        PrivateToll     = SUM(CASE WHEN Category = N'TOLL' THEN PrivateAmount ELSE 0 END),
        PrivateCount    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN IsPrivate ELSE 0 END),
        BankLineTotal   = SUM(CASE WHEN Category = N'BANK'  THEN Amount ELSE 0 END) + SUM(BankChargeLine),
        VATTotal        = SUM(VAT),
        Litres          = SUM(Litres),
        FuelCount       = SUM(CASE WHEN Category = N'FUEL' THEN 1 ELSE 0 END),
        OilCount        = SUM(CASE WHEN Category = N'OIL'  THEN 1 ELSE 0 END),
        TollCount       = SUM(CASE WHEN Category = N'TOLL' THEN 1 ELSE 0 END),
        LineCount       = COUNT(*),
        ClaimedLines    = SUM(IsClaimed)
    FROM dbo.FP_vw_000_PetrolLines
    WHERE AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
),
H AS
(
    SELECT
        AccountKey, StatementMonth,
        StatementId     = MAX(StatementId),
        AccountHolder   = MAX(AccountHolder),
        AccountNumber   = MAX(AccountNumber),
        StatementDate   = MAX(StatementDateRaw),
        StatementValue  = SUM(StatementValue),
        SQLValue        = SUM(SQLValue),
        BankCharges     = SUM(BankCharges),
        HeaderCount     = COUNT(*)
    FROM dbo.FP_vw_000_Statements
    WHERE AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
)
SELECT
    AccountKey        = COALESCE(h.AccountKey, l.AccountKey),
    AccountNumber     = COALESCE(NULLIF(h.AccountNumber, N''), l.AccountNumber),
    AccountHolder     = COALESCE(NULLIF(h.AccountHolder, N''), l.CardHolder, N''),
    StatementId       = h.StatementId,
    StatementMonth    = COALESCE(h.StatementMonth, l.StatementMonth),
    StatementDate     = COALESCE(NULLIF(h.StatementDate, N''), l.LineStatementDate, N''),
    PetrolTotal       = CAST(ISNULL(l.PetrolTotal, 0) AS DECIMAL(18,2)),
    OilTotal          = CAST(ISNULL(l.OilTotal, 0)    AS DECIMAL(18,2)),
    TollTotal         = CAST(ISNULL(l.TollTotal, 0)   AS DECIMAL(18,2)),
    OtherTotal        = CAST(ISNULL(l.OtherTotal, 0)  AS DECIMAL(18,2)),
    GrandTotal        = CAST(CASE WHEN ISNULL(l.LineCount, 0) > 0
                                  THEN l.PetrolTotal + l.OilTotal + l.TollTotal
                                  ELSE ISNULL(h.StatementValue, 0) END AS DECIMAL(18,2)),
    TotalSource       = CASE WHEN ISNULL(l.LineCount, 0) > 0 THEN N'Lines' ELSE N'Header' END,
    PrivateTotal      = CAST(ISNULL(l.PrivateTotal, 0)  AS DECIMAL(18,2)),
    PrivatePetrol     = CAST(ISNULL(l.PrivatePetrol, 0) AS DECIMAL(18,2)),
    PrivateOil        = CAST(ISNULL(l.PrivateOil, 0)    AS DECIMAL(18,2)),
    PrivateToll       = CAST(ISNULL(l.PrivateToll, 0)   AS DECIMAL(18,2)),
    PrivateCount      = ISNULL(l.PrivateCount, 0),
    BusinessTotal     = CAST(CASE WHEN ISNULL(l.LineCount, 0) > 0
                                  THEN l.PetrolTotal + l.OilTotal + l.TollTotal - l.PrivateTotal
                                  ELSE ISNULL(h.StatementValue, 0) END AS DECIMAL(18,2)),
    BankChargeTotal   = CAST(CASE WHEN ISNULL(h.BankCharges, 0) <> 0 THEN h.BankCharges
                                  ELSE ISNULL(l.BankLineTotal, 0) END AS DECIMAL(18,2)),
    VATTotal          = CAST(ISNULL(l.VATTotal, 0) AS DECIMAL(18,2)),
    Litres            = CAST(ISNULL(l.Litres, 0)   AS DECIMAL(18,3)),
    StatementValue    = CAST(ISNULL(h.StatementValue, 0) AS DECIMAL(18,2)),
    SQLValue          = CAST(ISNULL(h.SQLValue, 0)       AS DECIMAL(18,2)),
    LineTotal         = CAST(ISNULL(l.PetrolTotal + l.OilTotal + l.TollTotal + l.OtherTotal, 0) AS DECIMAL(18,2)),
    FuelCount         = ISNULL(l.FuelCount, 0),
    OilCount          = ISNULL(l.OilCount, 0),
    TollCount         = ISNULL(l.TollCount, 0),
    LineCount         = ISNULL(l.LineCount, 0),
    ClaimedLines      = ISNULL(l.ClaimedLines, 0),
    HasHeader         = CASE WHEN h.AccountKey IS NULL THEN 0 ELSE 1 END,
    HeaderCount       = ISNULL(h.HeaderCount, 0)
FROM H AS h
FULL OUTER JOIN L AS l
       ON l.AccountKey = h.AccountKey
      AND l.StatementMonth = h.StatementMonth;
GO

/* One row per account per month - CLAIMED / PROCESSED lines only */
CREATE VIEW dbo.FP_vw_001_ClaimMonthly
AS
WITH C AS
(
    SELECT
        AccountKey, StatementMonth,
        ClaimRef        = MAX(NULLIF(ClaimRef, N'')),
        PetrolTotal     = SUM(CASE WHEN Category = N'FUEL'  THEN Amount ELSE 0 END),
        OilTotal        = SUM(CASE WHEN Category = N'OIL'   THEN Amount ELSE 0 END),
        TollTotal       = SUM(CASE WHEN Category = N'TOLL'  THEN Amount ELSE 0 END),
        OtherTotal      = SUM(CASE WHEN Category = N'OTHER' THEN Amount ELSE 0 END),
        PrivateTotal    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN PrivateAmount ELSE 0 END),
        PrivatePetrol   = SUM(CASE WHEN Category = N'FUEL' THEN PrivateAmount ELSE 0 END),
        PrivateOil      = SUM(CASE WHEN Category = N'OIL'  THEN PrivateAmount ELSE 0 END),
        PrivateToll     = SUM(CASE WHEN Category = N'TOLL' THEN PrivateAmount ELSE 0 END),
        PrivateCount    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN IsPrivate ELSE 0 END),
        FuelCount       = SUM(CASE WHEN Category = N'FUEL' THEN 1 ELSE 0 END),
        OilCount        = SUM(CASE WHEN Category = N'OIL'  THEN 1 ELSE 0 END),
        TollCount       = SUM(CASE WHEN Category = N'TOLL' THEN 1 ELSE 0 END),
        ClaimedLines    = COUNT(*)
    FROM dbo.FP_vw_000_PetrolLines
    WHERE IsClaimed = 1 AND AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
)
SELECT
    AccountKey          = c.AccountKey,
    AccountNumber       = ISNULL(s.AccountNumber, N''),
    AccountHolder       = ISNULL(s.AccountHolder, N''),
    StatementId         = s.StatementId,
    StatementMonth      = c.StatementMonth,
    StatementDate       = ISNULL(s.StatementDate, N''),
    ClaimRef            = c.ClaimRef,
    PetrolTotal         = CAST(c.PetrolTotal AS DECIMAL(18,2)),
    OilTotal            = CAST(c.OilTotal    AS DECIMAL(18,2)),
    TollTotal           = CAST(c.TollTotal   AS DECIMAL(18,2)),
    OtherTotal          = CAST(c.OtherTotal  AS DECIMAL(18,2)),
    GrandTotal          = CAST(c.PetrolTotal + c.OilTotal + c.TollTotal AS DECIMAL(18,2)),
    PrivateTotal        = CAST(c.PrivateTotal  AS DECIMAL(18,2)),
    PrivatePetrol       = CAST(c.PrivatePetrol AS DECIMAL(18,2)),
    PrivateOil          = CAST(c.PrivateOil    AS DECIMAL(18,2)),
    PrivateToll         = CAST(c.PrivateToll   AS DECIMAL(18,2)),
    PrivateCount        = c.PrivateCount,
    BusinessTotal       = CAST(c.PetrolTotal + c.OilTotal + c.TollTotal - c.PrivateTotal AS DECIMAL(18,2)),
    MissingReceiptTotal = CAST(NULL AS DECIMAL(18,2)),     -- no source column in the two main tables
    FuelCount           = c.FuelCount,
    OilCount            = c.OilCount,
    TollCount           = c.TollCount,
    ClaimedLines        = c.ClaimedLines,
    TotalLines          = ISNULL(s.LineCount, c.ClaimedLines),
    ClaimComplete       = CASE WHEN c.ClaimedLines >= ISNULL(s.LineCount, 0) THEN N'Yes' ELSE N'No' END,
    StatementValue      = ISNULL(s.StatementValue, 0),
    BankChargeTotal     = ISNULL(s.BankChargeTotal, 0)
FROM C AS c
LEFT JOIN dbo.FP_vw_002_StatementMonthly AS s
       ON s.AccountKey = c.AccountKey
      AND s.StatementMonth = c.StatementMonth;
GO

/* =====================================================================================
   3e. STORED PROCEDURES
   ===================================================================================== */

/* LOOKUP - "Last month" card. Always returns exactly ONE row.
     1) Claimed lines for the month BEFORE the current statement  (Claim)
     2) All lines / header for that month                         (Statement)
     3) Latest earlier claim / statement                          (... (latest))
     4) Nothing found                                             (None)
   Monthly data is read ONCE into table variables for this account, then reused. */
CREATE PROCEDURE dbo.FP_usp_001_LastMonthUsage
    @AccountNumber NVARCHAR(50),
    @StatementDate NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @key  NVARCHAR(50) = (SELECT K FROM dbo.FP_tf_002_AccountKey(@AccountNumber));
    DECLARE @d    DATE         = (SELECT D FROM dbo.FP_tf_001_ParseDate(@StatementDate));
    DECLARE @cur  DATE = CASE WHEN @d IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(@d), MONTH(@d), 1) END;
    IF @cur IS NULL
        SET @cur = DATEFROMPARTS(YEAR(DATEADD(HOUR, 2, SYSUTCDATETIME())), MONTH(DATEADD(HOUR, 2, SYSUTCDATETIME())), 1);
    DECLARE @prev DATE = DATEADD(MONTH, -1, @cur);

    DECLARE @s TABLE
    (
        StatementMonth DATE PRIMARY KEY, StatementDate NVARCHAR(50), StatementId INT, AccountHolder NVARCHAR(200),
        PetrolTotal DECIMAL(18,2), OilTotal DECIMAL(18,2), TollTotal DECIMAL(18,2), GrandTotal DECIMAL(18,2),
        PrivateTotal DECIMAL(18,2), PrivateCount INT, BusinessTotal DECIMAL(18,2),
        FuelCount INT, OilCount INT, TollCount INT,
        StatementValue DECIMAL(18,2), BankChargeTotal DECIMAL(18,2), SQLValue DECIMAL(18,2), LineCount INT
    );
    DECLARE @c TABLE
    (
        StatementMonth DATE PRIMARY KEY, StatementDate NVARCHAR(50), ClaimRef NVARCHAR(50),
        PetrolTotal DECIMAL(18,2), OilTotal DECIMAL(18,2), TollTotal DECIMAL(18,2), GrandTotal DECIMAL(18,2),
        PrivateTotal DECIMAL(18,2), PrivateCount INT, BusinessTotal DECIMAL(18,2),
        FuelCount INT, OilCount INT, TollCount INT
    );

    IF @key <> N''
    BEGIN
        INSERT @s
        SELECT StatementMonth, StatementDate, StatementId, AccountHolder,
               PetrolTotal, OilTotal, TollTotal, GrandTotal, PrivateTotal, PrivateCount, BusinessTotal,
               FuelCount, OilCount, TollCount, StatementValue, BankChargeTotal, SQLValue, LineCount
        FROM dbo.FP_vw_002_StatementMonthly
        WHERE AccountKey = @key AND StatementMonth < @cur;

        INSERT @c
        SELECT StatementMonth, StatementDate, ClaimRef,
               PetrolTotal, OilTotal, TollTotal, GrandTotal, PrivateTotal, PrivateCount, BusinessTotal,
               FuelCount, OilCount, TollCount
        FROM dbo.FP_vw_001_ClaimMonthly
        WHERE AccountKey = @key AND StatementMonth < @cur;
    END

    DECLARE @r TABLE
    (
        Src NVARCHAR(30), StatementMonth DATE, StatementDate NVARCHAR(50), ClaimRef NVARCHAR(50),
        PetrolTotal DECIMAL(18,2), OilTotal DECIMAL(18,2), TollTotal DECIMAL(18,2), GrandTotal DECIMAL(18,2),
        PrivateTotal DECIMAL(18,2), FuelCount INT, OilCount INT, TollCount INT,
        StatementId INT, AccountHolder NVARCHAR(200), StatementValue DECIMAL(18,2),
        BankCharges DECIMAL(18,2), SQLValue DECIMAL(18,2), LineCount INT,
        PrivateCount INT, BusinessTotal DECIMAL(18,2)
    );

    /* 1) claim for exact previous month */
    INSERT @r
    SELECT TOP (1) N'Claim', c.StatementMonth, c.StatementDate, c.ClaimRef,
           c.PetrolTotal, c.OilTotal, c.TollTotal, c.GrandTotal, c.PrivateTotal,
           c.FuelCount, c.OilCount, c.TollCount,
           s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
           c.PrivateCount, c.BusinessTotal
    FROM @c AS c LEFT JOIN @s AS s ON s.StatementMonth = c.StatementMonth
    WHERE c.StatementMonth = @prev;

    /* 2) statement for exact previous month */
    IF NOT EXISTS (SELECT 1 FROM @r)
        INSERT @r
        SELECT TOP (1) N'Statement', s.StatementMonth, s.StatementDate, NULL,
               s.PetrolTotal, s.OilTotal, s.TollTotal, s.GrandTotal, s.PrivateTotal,
               s.FuelCount, s.OilCount, s.TollCount,
               s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
               s.PrivateCount, s.BusinessTotal
        FROM @s AS s
        WHERE s.StatementMonth = @prev;

    /* 3) latest earlier month (claim first, then statement) */
    IF NOT EXISTS (SELECT 1 FROM @r)
        INSERT @r
        SELECT TOP (1) N'Claim (latest)', c.StatementMonth, c.StatementDate, c.ClaimRef,
               c.PetrolTotal, c.OilTotal, c.TollTotal, c.GrandTotal, c.PrivateTotal,
               c.FuelCount, c.OilCount, c.TollCount,
               s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
               c.PrivateCount, c.BusinessTotal
        FROM @c AS c LEFT JOIN @s AS s ON s.StatementMonth = c.StatementMonth
        ORDER BY c.StatementMonth DESC;

    IF NOT EXISTS (SELECT 1 FROM @r)
        INSERT @r
        SELECT TOP (1) N'Statement (latest)', s.StatementMonth, s.StatementDate, NULL,
               s.PetrolTotal, s.OilTotal, s.TollTotal, s.GrandTotal, s.PrivateTotal,
               s.FuelCount, s.OilCount, s.TollCount,
               s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
               s.PrivateCount, s.BusinessTotal
        FROM @s AS s
        ORDER BY s.StatementMonth DESC;

    /* 3-month average (claim total preferred per month, else statement total) */
    DECLARE @avg3 DECIMAL(18,2);
    SELECT @avg3 = CAST(AVG(COALESCE(c.GrandTotal, s.GrandTotal)) AS DECIMAL(18,2))
    FROM @s AS s
    LEFT JOIN @c AS c ON c.StatementMonth = s.StatementMonth
    WHERE s.StatementMonth >= DATEADD(MONTH, -3, @cur);

    /* Output - original 15 columns unchanged, 8 extra at the end */
    SELECT TOP (1)
        ISNULL(r.Src, N'None')                                                                            AS LM_Source,
        ISNULL(CONVERT(VARCHAR(10), r.StatementMonth, 23), '')                                            AS LM_Month,
        ISNULL(LEFT(DATENAME(MONTH, r.StatementMonth), 3) + ' ' + CAST(YEAR(r.StatementMonth) AS VARCHAR(4)), '') AS LM_Label,
        ISNULL(r.StatementDate, N'')                                                                      AS LM_StatementDate,
        ISNULL(r.ClaimRef, N'')                                                                           AS LM_ClaimRef,
        CAST(ISNULL(r.PetrolTotal, 0) AS DECIMAL(18,2))                                                   AS LM_Petrol,
        CAST(ISNULL(r.OilTotal, 0)    AS DECIMAL(18,2))                                                   AS LM_Oil,
        CAST(ISNULL(r.TollTotal, 0)   AS DECIMAL(18,2))                                                   AS LM_Toll,
        CAST(ISNULL(r.GrandTotal, 0)  AS DECIMAL(18,2))                                                   AS LM_Total,
        ISNULL(CAST(r.PrivateTotal AS VARCHAR(30)), '')                                                   AS LM_Private,
        CAST('' AS VARCHAR(30))                                                                           AS LM_Missing,
        ISNULL(r.FuelCount, 0)                                                                            AS LM_FuelCount,
        ISNULL(r.OilCount, 0)                                                                             AS LM_OilCount,
        ISNULL(r.TollCount, 0)                                                                            AS LM_TollCount,
        ISNULL(CAST(@avg3 AS VARCHAR(30)), '')                                                            AS LM_Avg3,
        ISNULL(CAST(r.StatementId AS VARCHAR(20)), '')                                                    AS LM_StatementId,
        ISNULL(r.AccountHolder, N'')                                                                      AS LM_AccountHolder,
        CAST(ISNULL(r.StatementValue, 0) AS DECIMAL(18,2))                                                AS LM_StatementValue,
        CAST(ISNULL(r.BankCharges, 0)    AS DECIMAL(18,2))                                                AS LM_BankCharges,
        CAST(ISNULL(r.SQLValue, 0)       AS DECIMAL(18,2))                                                AS LM_SQLValue,
        ISNULL(r.LineCount, 0)                                                                            AS LM_LineCount,
        ISNULL(r.PrivateCount, 0)                                                                         AS LM_PrivateCount,
        CAST(ISNULL(r.BusinessTotal, 0) AS DECIMAL(18,2))                                                 AS LM_Business
    FROM (SELECT 1 AS x) AS d
    LEFT JOIN @r AS r ON 1 = 1;
END
GO

/* WORKFLOW WRITE-BACK - mark one [Petrol Details] line as private / business.
     @UID            the line's [UID]
     @IsPrivate      1/Yes/True/Private/On = private, anything else = business
     @PrivateAmount  optional part-private amount; blank = whole line when private
   Returns: Result (OK / NOT FOUND / NO UID / BAD AMOUNT), RowsUpdated, UID */
CREATE PROCEDURE dbo.FP_usp_002_SetLinePrivate
    @UID           NVARCHAR(100),
    @IsPrivate     NVARCHAR(20)  = N'0',
    @PrivateAmount NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @u   NVARCHAR(100) = LTRIM(RTRIM(ISNULL(@UID, N'')));
    DECLARE @p   BIT = CASE WHEN UPPER(LTRIM(RTRIM(ISNULL(@IsPrivate, N'')))) IN (N'1', N'Y', N'YES', N'TRUE', N'PRIVATE', N'ON') THEN 1 ELSE 0 END;
    DECLARE @amt DECIMAL(18,2) = (SELECT V FROM dbo.FP_tf_004_ToMoney(@PrivateAmount));

    IF @u = N''
    BEGIN
        SELECT Result = N'NO UID', RowsUpdated = 0, [UID] = @u;
        RETURN;
    END

    IF NULLIF(LTRIM(RTRIM(ISNULL(@PrivateAmount, N''))), N'') IS NOT NULL AND @amt IS NULL
    BEGIN
        SELECT Result = N'BAD AMOUNT', RowsUpdated = 0, [UID] = @u;
        RETURN;
    END

    UPDATE d
    SET [Private]        = @p,
        [Private Amount] = CASE WHEN @p = 1 AND @amt IS NOT NULL
                                 AND ABS(@amt) < ABS(COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Amount]), ma.V))
                                THEN @amt          -- part-private
                                ELSE NULL END      -- whole line (or business)
    FROM dbo.[Petrol Details] AS d
    CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Amount])) AS ma
    WHERE LTRIM(RTRIM(CONVERT(NVARCHAR(100), d.[UID]))) = @u;

    DECLARE @n INT = @@ROWCOUNT;
    SELECT Result = CASE WHEN @n = 0 THEN N'NOT FOUND' ELSE N'OK' END, RowsUpdated = @n, [UID] = @u;
END
GO

PRINT N'FP_04: functions, views and procs recreated.';
GO

/* =====================================================================================
   4. RE-APPLY PERMISSIONS + REFRESH DEPENDENT VIEWS
   ===================================================================================== */
DECLARE @sql NVARCHAR(MAX), @ok INT = 0, @bad INT = 0;

DECLARE perm_cur CURSOR LOCAL FAST_FORWARD FOR
    SELECT CASE WHEN StateDesc = N'DENY' THEN N'DENY ' ELSE N'GRANT ' END
         + PermissionName + N' ON dbo.' + QUOTENAME(ObjName) + N' TO ' + QUOTENAME(Grantee)
         + CASE WHEN StateDesc = N'GRANT_WITH_GRANT_OPTION' THEN N' WITH GRANT OPTION' ELSE N'' END
    FROM (SELECT DISTINCT ObjName, PermissionName, StateDesc, Grantee
          FROM dbo.FP_PermBackup
          WHERE OBJECT_ID(N'dbo.' + QUOTENAME(ObjName)) IS NOT NULL) AS b;
OPEN perm_cur;
FETCH NEXT FROM perm_cur INTO @sql;
WHILE @@FETCH_STATUS = 0
BEGIN
    BEGIN TRY
        EXEC (@sql);
        SET @ok += 1;
        PRINT N'  re-applied: ' + @sql;
    END TRY
    BEGIN CATCH
        SET @bad += 1;
        PRINT N'  FAILED    : ' + @sql + N'  -> ' + ERROR_MESSAGE();
    END CATCH
    FETCH NEXT FROM perm_cur INTO @sql;
END
CLOSE perm_cur; DEALLOCATE perm_cur;
PRINT N'FP_04: permissions re-applied: ' + CAST(@ok AS NVARCHAR(10)) + N', failed: ' + CAST(@bad AS NVARCHAR(10));

/* refresh other (non-schemabound) views that use these objects so their metadata is current */
DECLARE @v SYSNAME;
DECLARE dep_cur CURSOR LOCAL FAST_FORWARD FOR
    SELECT DISTINCT DepName FROM #FP_Deps WHERE OBJECT_ID(N'tempdb..#FP_Deps') IS NOT NULL AND DepType = N'VIEW' AND OBJECT_ID(N'dbo.' + QUOTENAME(DepName)) IS NOT NULL;
OPEN dep_cur;
FETCH NEXT FROM dep_cur INTO @v;
WHILE @@FETCH_STATUS = 0
BEGIN
    BEGIN TRY
        EXEC sys.sp_refreshview @viewname = @v;
        PRINT N'  refreshed view: ' + @v;
    END TRY
    BEGIN CATCH
        PRINT N'  REFRESH FAILED: ' + @v + N' -> ' + ERROR_MESSAGE() + N'  (send me this view)';
    END CATCH
    FETCH NEXT FROM dep_cur INTO @v;
END
CLOSE dep_cur; DEALLOCATE dep_cur;
GO

/* =====================================================================================
   5. SUMMARY - every object must show Exists = Yes
   ===================================================================================== */
SELECT f.DropOrder, Object = N'dbo.' + f.ObjName, f.DropType,
       [Exists]  = CASE WHEN o.object_id IS NULL THEN N'NO - check Messages' ELSE N'Yes' END,
       CreatedAt = o.create_date
FROM (VALUES (N'FP_usp_001_LastMonthUsage',  1, N'PROCEDURE'), (N'FP_usp_002_SetLinePrivate',  2, N'PROCEDURE'),
             (N'FP_vw_001_ClaimMonthly',     3, N'VIEW'),      (N'FP_vw_002_StatementMonthly', 4, N'VIEW'),
             (N'FP_vw_000_PetrolLines',      5, N'VIEW'),      (N'FP_vw_000_Statements',       6, N'VIEW'),
             (N'FP_fn_001_ParseMonth',       7, N'FUNCTION'),  (N'FP_fn_002_AccountKey',       8, N'FUNCTION'),
             (N'FP_fn_003_ParseDate',        9, N'FUNCTION'),  (N'FP_fn_004_NameKey',         10, N'FUNCTION'),
             (N'FP_fn_005_ToMoney',         11, N'FUNCTION'),  (N'FP_tf_001_ParseDate',       12, N'FUNCTION'),
             (N'FP_tf_002_AccountKey',      13, N'FUNCTION'),  (N'FP_tf_003_NameKey',         14, N'FUNCTION'),
             (N'FP_tf_004_ToMoney',         15, N'FUNCTION')) AS f (ObjName, DropOrder, DropType)
LEFT JOIN sys.objects AS o ON o.name COLLATE DATABASE_DEFAULT = f.ObjName COLLATE DATABASE_DEFAULT AND o.schema_id = SCHEMA_ID(N'dbo')
ORDER BY f.DropOrder;

/* other objects that use these (procs/functions listed here are NOT auto-refreshed;
   they pick up the new objects on their next run) */
IF OBJECT_ID(N'tempdb..#FP_Deps') IS NOT NULL
    SELECT DependentObject = DepName, DepType, UsesObject FROM #FP_Deps ORDER BY DepName;

/* current grants on the rebuilt objects - the Laserfiche account should appear on the procs */
SELECT Object = o.name, p.permission_name, p.state_desc, Grantee = dp.name
FROM sys.database_permissions AS p
JOIN sys.objects AS o              ON o.object_id = p.major_id
JOIN sys.database_principals AS dp ON dp.principal_id = p.grantee_principal_id
WHERE p.class = 1 AND o.name LIKE N'FP[_]%'
ORDER BY o.name, dp.name;

PRINT N'FP_04 v2.4 DROP & RECREATE complete. Now run FP_04_Checks_v2.2.sql one block at a time.';
GO

SET NOEXEC OFF;
GO
