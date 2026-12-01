/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  FPD_02  v1.3.1
   Petrol Dashboard view built from TWO tables:
       dbo.Petrol_Statements   (header : one row per account per statement)
       dbo.[Petrol Details]    (lines  : petrol / toll / oil / bank charge transactions)
   -------------------------------------------------------------------------------------
   RUN ORDER
     1. FPD_00_HR_Setup.sql                       on az-san-data-hr   (done)
     2. FPD_01_Petrol_Dashboard_Build_v1.2.sql    on az-san-data-ecm  (HR link, cache, helpers)
     3. THIS SCRIPT (whole file)                  on az-san-data-ecm
   -------------------------------------------------------------------------------------
   JOIN RULE  (header -> lines)
     Account Number (spaces, dashes, leading zeros removed - text or numeric columns)
     + Statement Date (exact first, else nearest within +/- 7 days)
     If a line has no account number: AccountHolder = Name + same Statement Date.
   BANK CHARGES (no double counting)
     If the statement's detail lines carry bank charges -> use the line values.
     Otherwise the header BankCharges is placed ONCE on the first line of the statement.
   Objects (all safe to re-run):
     dbo.FPD_sp_900_ColExpr               helper - builds type-safe column expressions
     dbo.FPD_vw_000_StatementSource       Petrol_Statements, typed + account key
     dbo.FPD_vw_000_PetrolSource          Petrol Details, typed dates + account key
     dbo.FPD_vw_001_PetrolDashboard       lines + header + department     <-- main view
     dbo.FPD_vw_002_StatementDates        Statement Date dropdown (headers + lines)
     dbo.FPD_vw_004_StatementSummary      one row per statement + reconciliation
     dbo.FPD_sp_001_DashboardData         Laserfiche lookup procedure (extra columns added)
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

/* 0. PRE-CHECKS ------------------------------------------------------------------- */
DECLARE @db sysname = DB_NAME(), @miss nvarchar(400) = N'';
IF OBJECT_ID(N'dbo.Petrol_Statements')      IS NULL SET @miss += N' dbo.Petrol_Statements';
IF OBJECT_ID(N'dbo.[Petrol Details]')        IS NULL SET @miss += N' dbo.[Petrol Details]';
IF OBJECT_ID(N'dbo.FPD_fn_ToDate')           IS NULL SET @miss += N' dbo.FPD_fn_ToDate';
IF OBJECT_ID(N'dbo.FPD_fn_ToDecimal')        IS NULL SET @miss += N' dbo.FPD_fn_ToDecimal';
IF OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U') IS NULL SET @miss += N' dbo.FPD_002_UserDetails';
IF @miss <> N''
BEGIN
    RAISERROR(N'Missing in [%s]:%s. Run FPD_01_Petrol_Dashboard_Build_v1.2.sql first. Script stopped.', 16, 1, @db, @miss);
    SET NOEXEC ON;
END
GO
PRINT N'Connected to database: ' + DB_NAME();
GO

/* =====================================================================================
   1. HELPER - type-safe column expression builder
      Kind: D = date | N = decimal | A = account key | T = text | R = raw (native type)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE dbo.FPD_sp_900_ColExpr
    @Obj        nvarchar(300),
    @Alias      sysname,
    @Candidates nvarchar(1000),          -- pipe list, first match wins
    @Kind       char(1),
    @Expr       nvarchar(max) OUTPUT,
    @Found      nvarchar(300) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @col sysname, @typ sysname, @q nvarchar(300), @isNum bit, @isDate bit;

    SELECT TOP (1) @col = c.name, @typ = TYPE_NAME(c.system_type_id)
    FROM STRING_SPLIT(@Candidates, N'|', 1) AS s
    JOIN sys.columns AS c ON c.object_id = OBJECT_ID(@Obj) AND c.name = LTRIM(RTRIM(s.value))
    ORDER BY s.ordinal;

    SET @Found  = ISNULL(@col + N' (' + @typ + N')', N'(not found)');
    SET @q      = @Alias + N'.' + QUOTENAME(@col);
    SET @isNum  = CASE WHEN @typ IN (N'tinyint',N'smallint',N'int',N'bigint',N'decimal',N'numeric',N'float',N'real',N'money',N'smallmoney') THEN 1 ELSE 0 END;
    SET @isDate = CASE WHEN @typ IN (N'date',N'datetime',N'datetime2',N'smalldatetime',N'datetimeoffset') THEN 1 ELSE 0 END;

    IF @col IS NULL
        SET @Expr = CASE @Kind WHEN 'D' THEN N'CAST(NULL AS date)'
                               WHEN 'N' THEN N'CAST(0 AS decimal(18,2))'
                               ELSE N'CAST(NULL AS nvarchar(200))' END;
    ELSE IF @Kind = 'R'
        SET @Expr = @q;
    ELSE IF @Kind = 'D'
        SET @Expr = CASE
            WHEN @isDate = 1 THEN N'CONVERT(date, ' + @q + N')'
            WHEN @isNum  = 1 THEN N'CASE WHEN CONVERT(float, ' + @q + N') BETWEEN 20000 AND 80000 '
                                + N'THEN DATEADD(DAY, CONVERT(int, FLOOR(CONVERT(float, ' + @q + N'))) - 2, CONVERT(date, ''19000101'')) '
                                + N'WHEN CONVERT(float, ' + @q + N') BETWEEN 19000101 AND 29991231 '
                                + N'THEN TRY_CONVERT(date, CONVERT(varchar(8), CONVERT(int, CONVERT(float, ' + @q + N'))), 112) END'
            ELSE N'(SELECT f.d FROM dbo.FPD_fn_ToDate(CONVERT(nvarchar(50), ' + @q + N')) AS f)' END;
    ELSE IF @Kind = 'N'
        SET @Expr = CASE WHEN @isNum = 1
                         THEN N'CONVERT(decimal(18,2), ISNULL(' + @q + N', 0))'
                         ELSE N'(SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), ' + @q + N')) AS f)' END;
    ELSE IF @Kind = 'A'
        SET @Expr = CASE WHEN @isNum = 1
                         THEN N'CONVERT(nvarchar(50), CONVERT(decimal(38,0), ' + @q + N')) COLLATE DATABASE_DEFAULT'
                         ELSE N'NULLIF(REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(CONVERT(nvarchar(50), ' + @q
                            + N'))), N'' '', N''''), N''-'', N''''), NCHAR(160), N''''), N'''''''', N''''), N'''') COLLATE DATABASE_DEFAULT' END;
    ELSE  -- 'T'
        SET @Expr = N'NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), ' + @q + N'))), N'''') COLLATE DATABASE_DEFAULT';
END
GO

/* =====================================================================================
   2. dbo.FPD_vw_000_StatementSource  (Petrol_Statements)
   ===================================================================================== */
DECLARE @o nvarchar(300) = N'dbo.Petrol_Statements', @f nvarchar(300), @sql nvarchar(max),
        @eId nvarchar(max), @eHolder nvarchar(max), @eAcct nvarchar(max), @eAcctTxt nvarchar(max),
        @eDate nvarchar(max), @eSql nvarchar(max), @eVal nvarchar(max), @eBank nvarchar(max);

EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'StatementId|Statement Id|ID',                 'R', @eId OUTPUT,      @f OUTPUT; PRINT N'  Statements.StatementId    <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'AccountHolder|Account Holder|Name',           'T', @eHolder OUTPUT,  @f OUTPUT; PRINT N'  Statements.AccountHolder  <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'AccountNumber|Account Number',                'A', @eAcct OUTPUT,    @f OUTPUT; PRINT N'  Statements.AccountNumber  <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'AccountNumber|Account Number',                'T', @eAcctTxt OUTPUT, @f OUTPUT;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'StatementDate|Statement Date',                'D', @eDate OUTPUT,    @f OUTPUT; PRINT N'  Statements.StatementDate  <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'SQLValue|SQL Value',                          'N', @eSql OUTPUT,     @f OUTPUT; PRINT N'  Statements.SQLValue       <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'StatementValue|Statement Value',              'N', @eVal OUTPUT,     @f OUTPUT; PRINT N'  Statements.StatementValue <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N's', N'BankCharges|Bank Charges',                    'N', @eBank OUTPUT,    @f OUTPUT; PRINT N'  Statements.BankCharges    <- ' + @f;

SET @sql = N'CREATE OR ALTER VIEW dbo.FPD_vw_000_StatementSource
AS
/* Auto-built by FPD_02 v1.3.1 */
SELECT StatementIdRaw  = ' + @eId + N',
       StatementId     = CONVERT(nvarchar(50), ' + @eId + N') COLLATE DATABASE_DEFAULT,
       AccountHolder   = ' + @eHolder + N',
       AccountNumber   = ' + @eAcctTxt + N',
       AcctKey         = CASE WHEN ISNULL(ak.k, N'''') = N'''' THEN NULL ELSE SUBSTRING(ak.k, PATINDEX(N''%[^0]%'', ak.k + N''.''), 50) END,
       StmtDate        = ' + @eDate + N',
       SQLValue        = ' + @eSql + N',
       StatementValue  = ' + @eVal + N',
       HdrBankCharges  = ' + @eBank + N'
FROM dbo.Petrol_Statements AS s
CROSS APPLY (SELECT k = ' + @eAcct + N') AS ak;';
EXEC sys.sp_executesql @sql;
PRINT N'dbo.FPD_vw_000_StatementSource created.';
GO

/* =====================================================================================
   3. dbo.FPD_vw_000_PetrolSource  ([Petrol Details])
   ===================================================================================== */
DECLARE @o nvarchar(300) = N'dbo.[Petrol Details]', @f nvarchar(300), @sql nvarchar(max),
        @eSD nvarchar(max), @eT1 nvarchar(max), @eT2 nvarchar(max), @eAcct nvarchar(max);

EXEC dbo.FPD_sp_900_ColExpr @o, N'p', N'Statement Date|StatementDate',                     'D', @eSD OUTPUT,   @f OUTPUT; PRINT N'  Details.Statement Date      <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N'p', N'Date of Transaction|Transaction Date',            'D', @eT1 OUTPUT,   @f OUTPUT; PRINT N'  Details.Date of Transaction <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N'p', N'Date',                                            'D', @eT2 OUTPUT,   @f OUTPUT; PRINT N'  Details.Date                <- ' + @f;
EXEC dbo.FPD_sp_900_ColExpr @o, N'p', N'Account Number|AccountNumber',                    'A', @eAcct OUTPUT, @f OUTPUT; PRINT N'  Details.Account Number      <- ' + @f;

SET @sql = N'CREATE OR ALTER VIEW dbo.FPD_vw_000_PetrolSource
AS
/* Auto-built by FPD_02 v1.3.1 */
SELECT p.*,
       FPD_StatementDate = ' + @eSD + N',
       FPD_TxnDate       = COALESCE(' + @eT1 + N', ' + @eT2 + N'),
       FPD_AcctKey       = CASE WHEN ISNULL(ak.k, N'''') = N'''' THEN NULL ELSE SUBSTRING(ak.k, PATINDEX(N''%[^0]%'', ak.k + N''.''), 50) END
FROM dbo.[Petrol Details] AS p
CROSS APPLY (SELECT k = ' + @eAcct + N') AS ak;';
EXEC sys.sp_executesql @sql;
PRINT N'dbo.FPD_vw_000_PetrolSource created.';
GO

/* =====================================================================================
   4. MAIN VIEW - dbo.FPD_vw_001_PetrolDashboard
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_001_PetrolDashboard
AS
WITH L AS
(
    SELECT
        StatementIdRaw  = h.StatementIdRaw,
        StatementId     = h.StatementId,
        AccountHolder   = h.AccountHolder,
        HdrAccountNo    = h.AccountNumber,
        StatementValue  = h.StatementValue,
        SQLValue        = h.SQLValue,
        HdrBankCharges  = ISNULL(h.HdrBankCharges, 0),
        HeaderMatched   = CASE WHEN h.StatementId IS NULL AND h.StmtDate IS NULL THEN N'N' ELSE N'Y' END,
        StatementDate   = COALESCE(h.StmtDate, p.FPD_StatementDate),
        AcctKey         = p.FPD_AcctKey,
        NameClean       = nm.NameClean,
        HolderClean     = hn.HolderClean,
        TxnDate         = p.FPD_TxnDate,
        Location        = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(200), p.[Location]))), N''),
        TxnType         = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(100), p.[Transaction Type]))), N''),
        FuelType        = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50),  p.[Fuel Type]))), N''),
        Claim           = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50),  p.[Claim]))), N''),
        Processed       = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50),  p.[Processed]))), N''),
        AccountNumber   = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50),  p.[Account Number]))), N''),
        [UID]           = ISNULL(CONVERT(nvarchar(100), p.[UID]), N''),
        [Sort]          = p.[Sort],
        Category        = cat.Category,
        Amt             = amt.v,
        VAT             = vat.v,
        LineBank        = CAST(CASE WHEN cat.Category = N'Bank Charges'
                                    THEN CASE WHEN amt.v <> 0 THEN amt.v ELSE bc.v END
                                    ELSE bc.v END AS decimal(18,2)),
        Litres          = lit.v,
        Mileage         = km.v
    FROM dbo.FPD_vw_000_PetrolSource AS p
    CROSS APPLY (SELECT NameClean = LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(200), ISNULL(p.[Name], N'')),
                                     N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS nm
    /* ---- statement header: exact account + date, else nearest date within 7 days,
            else (no account on line) holder name + exact date ---- */
    OUTER APPLY (SELECT TOP (1) s.StatementIdRaw, s.StatementId, s.AccountHolder, s.AccountNumber,
                        s.StmtDate, s.StatementValue, s.SQLValue, s.HdrBankCharges
                 FROM dbo.FPD_vw_000_StatementSource AS s
                 WHERE (    p.FPD_AcctKey IS NOT NULL
                        AND s.AcctKey = p.FPD_AcctKey
                        AND s.StmtDate BETWEEN DATEADD(DAY, -7, p.FPD_StatementDate) AND DATEADD(DAY, 7, p.FPD_StatementDate))
                    OR (    p.FPD_AcctKey IS NULL
                        AND nm.NameClean <> N''
                        AND s.AccountHolder = nm.NameClean
                        AND s.StmtDate = p.FPD_StatementDate)
                 ORDER BY ABS(DATEDIFF(DAY, s.StmtDate, p.FPD_StatementDate)), s.StatementIdRaw DESC) AS h
    CROSS APPLY (SELECT HolderClean = LTRIM(RTRIM(REPLACE(REPLACE(ISNULL(h.AccountHolder, N''), N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS hn
    CROSS APPLY (SELECT v = COALESCE(TRY_CONVERT(decimal(18,2), p.[Amount]),
                                     (SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), p.[Amount])) AS f))) AS amt
    CROSS APPLY (SELECT v = COALESCE(TRY_CONVERT(decimal(18,2), p.[VAT]),
                                     (SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), p.[VAT])) AS f))) AS vat
    CROSS APPLY (SELECT v = COALESCE(TRY_CONVERT(decimal(18,2), p.[Bank Charges]),
                                     (SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), p.[Bank Charges])) AS f))) AS bc
    CROSS APPLY (SELECT v = COALESCE(TRY_CONVERT(decimal(18,2), p.[Litres]),
                                     (SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), p.[Litres])) AS f))) AS lit
    CROSS APPLY (SELECT v = COALESCE(TRY_CONVERT(decimal(18,2), p.[Mileage]),
                                     (SELECT f.v FROM dbo.FPD_fn_ToDecimal(CONVERT(nvarchar(100), p.[Mileage])) AS f))) AS km
    CROSS APPLY (SELECT typ = UPPER(ISNULL(CONVERT(nvarchar(100), p.[Transaction Type]), N'')),
                        loc = UPPER(ISNULL(CONVERT(nvarchar(200), p.[Location]), N'')),
                        fue = LTRIM(RTRIM(ISNULL(CONVERT(nvarchar(50), p.[Fuel Type]), N'')))) AS t
    CROSS APPLY (SELECT Category = CASE
                     WHEN ISNULL(lit.v, 0) > 0                                              THEN N'Petrol'
                     WHEN t.typ LIKE N'%TOLL%'  OR t.typ LIKE N'%E-TAG%' OR t.typ LIKE N'%ETAG%'
                       OR t.loc LIKE N'%TOLL%'  OR t.loc LIKE N'%PLAZA%' OR t.loc LIKE N'%SANRAL%' THEN N'Toll'
                     WHEN t.typ LIKE N'%BANK%'  OR t.typ LIKE N'%CHARGE%' OR t.typ LIKE N'%CARD FEE%'
                       OR t.typ LIKE N'%ADMIN FEE%' OR t.typ LIKE N'%INTEREST%'                 THEN N'Bank Charges'
                     WHEN t.typ LIKE N'%OIL%'   OR t.typ LIKE N'%LUBRIC%'                       THEN N'Oil'
                     WHEN t.typ LIKE N'%PETROL%' OR t.typ LIKE N'%FUEL%' OR t.typ LIKE N'%DIESEL%'
                       OR t.typ LIKE N'%UNLEADED%' OR t.typ LIKE N'%ULP%' OR t.fue <> N''        THEN N'Petrol'
                     ELSE N'Other' END) AS cat
),
K AS
(
    SELECT L.*,
           StmtKey = COALESCE(L.StatementId,
                              ISNULL(L.AcctKey, L.NameClean) + N'|' + ISNULL(CONVERT(nchar(10), L.StatementDate, 23), N''))
    FROM L
),
W AS
(
    SELECT K.*,
           LineNum       = ROW_NUMBER() OVER (PARTITION BY K.StmtKey ORDER BY K.TxnDate, K.[Sort], K.[UID]),
           DtlBankTotal = SUM(K.LineBank) OVER (PARTITION BY K.StmtKey)
    FROM K
)
SELECT
    StatementId      = ISNULL(w.StatementId, N''),
    StatementDate    = w.StatementDate,
    StatementDateKey = CAST(CONVERT(char(10), w.StatementDate, 23) AS nvarchar(10)),
    StatementYear    = YEAR(w.StatementDate),
    StatementMonth   = DATENAME(MONTH, w.StatementDate),
    AccountHolder    = ISNULL(w.AccountHolder, N''),
    AccountNumber    = COALESCE(NULLIF(w.AccountNumber, N''), w.HdrAccountNo, N''),
    StatementValue   = w.StatementValue,
    SQLValue         = w.SQLValue,
    HeaderMatched    = w.HeaderMatched,
    EmpName          = COALESCE(NULLIF(w.NameClean, N''), NULLIF(w.HolderClean, N''), N'(No name)'),
    Department       = COALESCE(u.[Department], N'Unassigned'),
    ManagerName      = ISNULL(u.[ManName], N''),
    JobTitle         = ISNULL(u.[JobTitle], N''),
    StaffNumber      = ISNULL(u.[StaffNumber], N''),
    EmpLogin         = ISNULL(u.[Login], N''),
    DeptMatched      = CASE WHEN u.UserRowID IS NULL THEN N'N' ELSE N'Y' END,
    MatchType        = CASE WHEN u.UserRowID IS NULL THEN N'None' WHEN u.Exact = 1 THEN N'Exact' ELSE N'Initial+Surname' END,
    TxnDate          = w.TxnDate,
    TxnDateKey       = ISNULL(CONVERT(char(10), w.TxnDate, 23), ''),
    Location         = w.Location,
    TxnType          = w.TxnType,
    Category         = w.Category,
    FuelType         = w.FuelType,
    Amount           = CAST(CASE WHEN w.Category = N'Bank Charges' THEN 0 ELSE w.Amt END AS decimal(18,2)),
    VAT              = w.VAT,
    BankCharges      = bk.v,
    BankSource       = CASE WHEN w.HeaderMatched = N'N' OR w.DtlBankTotal <> 0 THEN N'Line'
                            WHEN w.LineNum = 1 AND w.HdrBankCharges <> 0       THEN N'Statement'
                            ELSE N'' END,
    PetrolAmt        = CAST(CASE WHEN w.Category = N'Petrol' THEN w.Amt ELSE 0 END AS decimal(18,2)),
    TollAmt          = CAST(CASE WHEN w.Category = N'Toll'   THEN w.Amt ELSE 0 END AS decimal(18,2)),
    OilAmt           = CAST(CASE WHEN w.Category = N'Oil'    THEN w.Amt ELSE 0 END AS decimal(18,2)),
    OtherAmt         = CAST(CASE WHEN w.Category = N'Other'  THEN w.Amt ELSE 0 END AS decimal(18,2)),
    LineTotal        = CAST(CASE WHEN w.Category = N'Bank Charges' THEN 0 ELSE w.Amt END + bk.v AS decimal(18,2)),
    Litres           = w.Litres,
    Mileage          = w.Mileage,
    Claim            = w.Claim,
    Processed        = w.Processed,
    [UID]            = w.[UID],
    [Sort]           = w.[Sort],
    LineNum           = w.LineNum
FROM W AS w
CROSS APPLY (SELECT v = CAST(CASE WHEN w.HeaderMatched = N'N' OR w.DtlBankTotal <> 0 THEN w.LineBank
                                  WHEN w.LineNum = 1 THEN w.HdrBankCharges
                                  ELSE 0 END AS decimal(18,2))) AS bk
CROSS APPLY (SELECT NSurname = NULLIF(REVERSE(LEFT(REVERSE(w.NameClean),   CHARINDEX(N' ', REVERSE(w.NameClean)   + N' ') - 1)), N''),
                    NInitial = NULLIF(LEFT(w.NameClean, 1), N''),
                    HSurname = NULLIF(REVERSE(LEFT(REVERSE(w.HolderClean), CHARINDEX(N' ', REVERSE(w.HolderClean) + N' ') - 1)), N''),
                    HInitial = NULLIF(LEFT(w.HolderClean, 1), N'')) AS ns
OUTER APPLY (SELECT TOP (1) ud.UserRowID, ud.[Login], ud.[Department], ud.[ManName], ud.[JobTitle], ud.[StaffNumber],
                    Exact = CASE WHEN ud.[Name] IN (w.NameClean, w.HolderClean)
                                   OR ud.[Login] = w.NameClean OR ud.[Email] = w.NameClean THEN 1 ELSE 0 END
             FROM dbo.FPD_002_UserDetails AS ud
             WHERE (w.NameClean <> N'' OR w.HolderClean <> N'')
               AND (   (w.NameClean   <> N'' AND (ud.[Name] = w.NameClean OR ud.[Login] = w.NameClean OR ud.[Email] = w.NameClean))
                    OR (w.HolderClean <> N'' AND  ud.[Name] = w.HolderClean)
                    OR (ud.[Surname] = ns.NSurname AND ud.[Initial] = ns.NInitial)
                    OR (ud.[Surname] = ns.HSurname AND ud.[Initial] = ns.HInitial))
             ORDER BY CASE WHEN ud.[Name] IN (w.NameClean, w.HolderClean)
                             OR ud.[Login] = w.NameClean OR ud.[Email] = w.NameClean THEN 0 ELSE 1 END,
                      ud.[IsActive] DESC,
                      ud.[EffectiveDate] DESC) AS u;
GO

/* =====================================================================================
   5. STATEMENT DATE DROPDOWN - statement headers + any line-only dates
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_002_StatementDates
AS
SELECT StatementDateKey   = CAST(CONVERT(char(10), x.d, 23)  AS nvarchar(10)),   -- 2026-10-31
       StatementDateLabel = CAST(CONVERT(nvarchar(20), x.d, 106) AS nvarchar(20)), -- 31 Oct 2026
       SortKey            = 99999999 - CONVERT(int, CONVERT(char(8), x.d, 112))
FROM (SELECT d = s.StmtDate          FROM dbo.FPD_vw_000_StatementSource AS s WHERE s.StmtDate IS NOT NULL
      UNION
      SELECT d = p.FPD_StatementDate FROM dbo.FPD_vw_000_PetrolSource    AS p WHERE p.FPD_StatementDate IS NOT NULL) AS x;
GO

/* =====================================================================================
   6. STATEMENT SUMMARY - one row per statement header + reconciliation
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_004_StatementSummary
AS
SELECT
    StatementId      = s.StatementId,
    StatementDate    = s.StmtDate,
    StatementDateKey = CAST(CONVERT(char(10), s.StmtDate, 23) AS nvarchar(10)),
    AccountHolder    = s.AccountHolder,
    AccountNumber    = s.AccountNumber,
    Department       = ISNULL(x.Department, N'Unassigned'),
    StatementValue   = s.StatementValue,
    SQLValue         = s.SQLValue,
    HdrBankCharges   = s.HdrBankCharges,
    Lines            = ISNULL(x.Lines, 0),
    PetrolTotal      = ISNULL(x.PetrolTotal, 0),
    TollTotal        = ISNULL(x.TollTotal, 0),
    OilTotal         = ISNULL(x.OilTotal, 0),
    OtherTotal       = ISNULL(x.OtherTotal, 0),
    BankTotal        = ISNULL(x.BankTotal, 0),
    DetailTotal      = ISNULL(x.DetailTotal, 0),
    Litres           = ISNULL(x.Litres, 0),
    DiffToStatement  = CAST(ISNULL(s.StatementValue, 0) - ISNULL(x.DetailTotal, 0) AS decimal(18,2)),
    DiffToSQL        = CAST(ISNULL(s.SQLValue, 0)       - ISNULL(x.DetailTotal, 0) AS decimal(18,2)),
    Reconciled       = CASE WHEN ISNULL(x.Lines, 0) = 0 THEN N'No lines'
                            WHEN ABS(ISNULL(s.StatementValue, 0) - ISNULL(x.DetailTotal, 0)) < 0.05 THEN N'Yes'
                            ELSE N'No' END
FROM dbo.FPD_vw_000_StatementSource AS s
OUTER APPLY (SELECT Lines       = COUNT(*),
                    Department  = MAX(v.Department),
                    PetrolTotal = SUM(v.PetrolAmt), TollTotal = SUM(v.TollAmt), OilTotal = SUM(v.OilAmt),
                    OtherTotal  = SUM(v.OtherAmt),  BankTotal = SUM(v.BankCharges),
                    DetailTotal = SUM(v.LineTotal), Litres    = SUM(v.Litres)
             FROM dbo.FPD_vw_001_PetrolDashboard AS v
             WHERE v.StatementId = s.StatementId
               AND s.StatementId IS NOT NULL) AS x;
GO

/* =====================================================================================
   7. LOOKUP PROCEDURE - same inputs; v1.2 columns kept + statement columns added
   ===================================================================================== */
CREATE OR ALTER PROCEDURE dbo.FPD_sp_001_DashboardData
    @StatementDate nvarchar(30)  = NULL,
    @Department    nvarchar(200) = NULL,
    @RunToken      nvarchar(300) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @d date = (SELECT d FROM dbo.FPD_fn_ToDate(LTRIM(RTRIM(ISNULL(@StatementDate, N'')))));
    DECLARE @dept nvarchar(200) = NULLIF(LTRIM(RTRIM(ISNULL(@Department, N''))), N'');
    IF @dept = N'All' SET @dept = NULL;

    DECLARE @expected nvarchar(300) = ISNULL(@StatementDate, N'') + N'|' + ISNULL(@Department, N'') + N'|';
    DECLARE @ok bit = CASE WHEN @d IS NOT NULL
                            AND @RunToken IS NOT NULL
                            AND LEFT(@RunToken, LEN(@expected)) = @expected THEN 1 ELSE 0 END;

    IF @ok = 1 AND OBJECT_ID(N'dbo.FPD_sp_002_RefreshUserDetails') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM dbo.FPD_002_UserDetails WHERE LoadedAt > DATEADD(HOUR, -12, SYSUTCDATETIME()))
        EXEC dbo.FPD_sp_002_RefreshUserDetails @Raise = 0;

    SELECT
        StatementDate  = v.StatementDateKey,
        EmpName        = v.EmpName,
        Department     = v.Department,
        ManagerName    = v.ManagerName,
        JobTitle       = v.JobTitle,
        TxnDate        = v.TxnDateKey,
        Location       = v.Location,
        TxnType        = v.TxnType,
        Category       = v.Category,
        FuelType       = v.FuelType,
        Amount         = CONVERT(nvarchar(30), v.Amount),
        VAT            = CONVERT(nvarchar(30), v.VAT),
        BankCharges    = CONVERT(nvarchar(30), v.BankCharges),
        Litres         = CONVERT(nvarchar(30), v.Litres),
        Mileage        = CONVERT(nvarchar(30), v.Mileage),
        Claim          = v.Claim,
        Processed      = v.Processed,
        DeptMatched    = v.DeptMatched,
        StatementId    = v.StatementId,
        AccountHolder  = v.AccountHolder,
        AccountNumber  = v.AccountNumber,
        StatementValue = CONVERT(nvarchar(30), v.StatementValue),
        LineTotal      = CONVERT(nvarchar(30), v.LineTotal)
    FROM dbo.FPD_vw_001_PetrolDashboard AS v
    WHERE @ok = 1
      AND v.StatementDate = @d
      AND (@dept IS NULL OR v.Department = @dept)
    ORDER BY v.EmpName, v.TxnDate, v.[Sort]
    OPTION (RECOMPILE);
END
GO

/* =====================================================================================
   8. VALIDATION
   ===================================================================================== */
-- 8.1 Row counts (DetailRows must equal ViewRows)
SELECT HeaderRows = (SELECT COUNT(*) FROM dbo.Petrol_Statements),
       DetailRows = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       ViewRows   = (SELECT COUNT(*) FROM dbo.FPD_vw_001_PetrolDashboard);

-- 8.2 Lines WITHOUT a statement header (check Account Number / Statement Date)
SELECT TOP (50) AccountNumber, StatementDateKey, EmpName, Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard
WHERE HeaderMatched = N'N'
GROUP BY AccountNumber, StatementDateKey, EmpName
ORDER BY Lines DESC;

-- 8.3 Statement headers WITHOUT lines
SELECT TOP (50) StatementId, StatementDateKey, AccountHolder, AccountNumber, StatementValue
FROM dbo.FPD_vw_004_StatementSummary
WHERE Lines = 0
ORDER BY StatementDate DESC;

-- 8.4 Reconciliation per statement date
SELECT StatementDateKey,
       Statements   = COUNT(*),
       Reconciled   = SUM(CASE WHEN Reconciled = N'Yes' THEN 1 ELSE 0 END),
       NotReconciled= SUM(CASE WHEN Reconciled = N'No'  THEN 1 ELSE 0 END),
       StatementVal = SUM(StatementValue),
       DetailTotal  = SUM(DetailTotal),
       Difference   = SUM(DiffToStatement)
FROM dbo.FPD_vw_004_StatementSummary
GROUP BY StatementDateKey
ORDER BY StatementDateKey DESC;

-- 8.5 Statement Date dropdown
SELECT StatementDateKey, StatementDateLabel FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey;

-- 8.6 Department match quality
SELECT MatchType, Names = COUNT(DISTINCT EmpName), Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard GROUP BY MatchType;

-- 8.7 Procedure test (latest statement, all departments)
DECLARE @lastDate nvarchar(30) = (SELECT TOP (1) StatementDateKey FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey);
DECLARE @tok nvarchar(300) = ISNULL(@lastDate, N'') + N'|All|123';
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = @tok;
GO
SET NOEXEC OFF;
GO
