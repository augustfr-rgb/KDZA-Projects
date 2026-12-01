/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  SQL build script  v1.1
   Laserfiche Forms 12 (Classic Designer) dashboard data layer
   -------------------------------------------------------------------------------------
   Source 1 : dbo.[Petrol Details]                    (this database - statement lines)
   Source 2 : [az-san-data-hr].[dbo].[User_Details]   (cross lookup for Department)

   v1.1 changes
     - Synonym now points to [az-san-data-hr].[dbo].[User_Details]
     - Pre-checks stop the script with a clear message if the HR table cannot be reached
     - Each view/procedure is created only after its dependencies are confirmed
     - Cross-database permission script for the Forms login added (section 8)

   Objects created (safe to re-run):
     1. dbo.FPD_syn_UserDetails             synonym -> [az-san-data-hr].[dbo].[User_Details]
     2. dbo.FPD_fn_ToDecimal                inline TVF - safe text/number -> decimal(18,2)
     3. dbo.FPD_fn_ToDate                   inline TVF - safe text/date   -> date
     4. dbo.FPD_vw_001_PetrolDashboard      cleaned + categorised + department joined
     5. dbo.FPD_vw_002_StatementDates       Statement Date dropdown source
     6. dbo.FPD_vw_003_Departments          Department dropdown source ("All" + list)
     7. dbo.FPD_sp_001_DashboardData        lookup procedure for the hidden table
     8. Permissions                         Forms login (statement DB + HR DB)
     9. Validation queries

   Run      : the WHOLE script in SSMS on the database that holds dbo.[Petrol Details]
              (AZ-SAN-DATA-ECM). Do not run it while connected to az-san-data-hr.
   Requires : SQL Server 2016 SP1+ (CREATE OR ALTER, TRY_CONVERT, THROW)
   ===================================================================================== */

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

/* =====================================================================================
   0. PRE-CHECKS
   ===================================================================================== */
IF OBJECT_ID(N'dbo.[Petrol Details]') IS NULL
    THROW 50000, N'dbo.[Petrol Details] not found. Connect SSMS to the statement database (AZ-SAN-DATA-ECM), not the HR database, then run again.', 1;
GO
IF DB_ID(N'az-san-data-hr') IS NULL
    THROW 50001, N'Database [az-san-data-hr] is not on this SQL instance. Use the linked-server synonym in section 1 (option B).', 1;
GO
IF OBJECT_ID(N'[az-san-data-hr].[dbo].[User_Details]') IS NULL
    THROW 50002, N'[az-san-data-hr].[dbo].[User_Details] not found or your login has no access. Check the schema name and permissions.', 1;
GO

/* =====================================================================================
   1. SYNONYM FOR USER_DETAILS
   -------------------------------------------------------------------------------------
   Option A (active): HR database on the same SQL instance.
   Option B         : HR database on another instance - comment out A, un-comment B,
                      replace [LINKED_SERVER_NAME] and remove pre-checks 50001/50002.
   The database name has hyphens - the square brackets are required.
   ===================================================================================== */
IF OBJECT_ID(N'dbo.FPD_syn_UserDetails', N'SN') IS NOT NULL
    DROP SYNONYM dbo.FPD_syn_UserDetails;
GO
-- OPTION A
CREATE SYNONYM dbo.FPD_syn_UserDetails FOR [az-san-data-hr].[dbo].[User_Details];
-- OPTION B
-- CREATE SYNONYM dbo.FPD_syn_UserDetails FOR [LINKED_SERVER_NAME].[az-san-data-hr].[dbo].[User_Details];
GO
-- Synonym test - must return rows, not an error
SELECT TOP (5) SynonymTest = 'OK', [Name], [Department], [Status] FROM dbo.FPD_syn_UserDetails;
GO

/* =====================================================================================
   2. HELPER - TEXT / NUMBER TO DECIMAL
   Handles: R prefix, spaces, non-breaking spaces, "1,234.56", "1234,56", "1 234.56"
   ===================================================================================== */
CREATE OR ALTER FUNCTION dbo.FPD_fn_ToDecimal (@v nvarchar(100))
RETURNS TABLE
AS
RETURN
    SELECT v = CAST(ISNULL(
                 CASE
                   WHEN c.s = N'' THEN 0
                   WHEN CHARINDEX(N',', c.s) > 0 AND CHARINDEX(N'.', c.s) = 0
                        AND CHARINDEX(N',', REVERSE(c.s)) = 3
                        THEN TRY_CONVERT(decimal(18,2), REPLACE(c.s, N',', N'.'))
                   ELSE TRY_CONVERT(decimal(18,2), REPLACE(c.s, N',', N''))
                 END, 0) AS decimal(18,2))
    FROM (SELECT s = REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(ISNULL(@v, N''))),
                       N'R', N''), N' ', N''), NCHAR(160), N'')) AS c;
GO

/* =====================================================================================
   3. HELPER - TEXT / DATE TO DATE
   Accepts: yyyy-mm-dd (with or without time), dd/mm/yyyy, yyyy/mm/dd, dd mon yyyy
   ===================================================================================== */
CREATE OR ALTER FUNCTION dbo.FPD_fn_ToDate (@s nvarchar(30))
RETURNS TABLE
AS
RETURN
    SELECT d = COALESCE(TRY_CONVERT(date, @s, 121),
                        TRY_CONVERT(date, @s, 103),
                        TRY_CONVERT(date, @s, 111),
                        TRY_CONVERT(date, @s, 106),
                        TRY_CONVERT(date, @s));
GO

/* =====================================================================================
   4. MAIN VIEW - dbo.FPD_vw_001_PetrolDashboard
   -------------------------------------------------------------------------------------
   * One row per [Petrol Details] line (User_Details matched TOP 1 - no duplicates).
   * Department: Name = User_Details Name / Login / Email; active record first, then
     latest Effective Date. No match -> 'Unassigned'.
   * Category: Petrol | Toll | Oil | Bank Charges | Other
   * Money split (no double counting):
       Amount      = value of Petrol / Toll / Oil / Other lines (0 on bank-charge lines)
       BankCharges = [Bank Charges] on Petrol / Toll / Oil / Other lines;
                     on bank-charge lines = Amount (or [Bank Charges] when Amount is 0)
       LineTotal   = Amount + BankCharges
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_001_PetrolDashboard
AS
SELECT
    StatementDate    = sd.d,
    StatementDateKey = CONVERT(char(10), sd.d, 23),
    StatementYear    = YEAR(sd.d),
    StatementMonth   = DATENAME(MONTH, sd.d),
    EmpName          = nm.NameClean,
    Department       = COALESCE(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Department]))), N''), N'Unassigned') COLLATE DATABASE_DEFAULT,
    ManagerName      = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Man Name]))), N'') COLLATE DATABASE_DEFAULT,
    JobTitle         = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Job_Title]))), N'') COLLATE DATABASE_DEFAULT,
    StaffNumber      = ISNULL(CONVERT(nvarchar(50), u.[Staff Number]), N'') COLLATE DATABASE_DEFAULT,
    EmpLogin         = ISNULL(CONVERT(nvarchar(200), u.[Login]), N'') COLLATE DATABASE_DEFAULT,
    DeptMatched      = CASE WHEN u.[Name] IS NULL THEN N'N' ELSE N'Y' END,
    TxnDate          = td.d,
    TxnDateKey       = ISNULL(CONVERT(char(10), td.d, 23), ''),
    Location         = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(200), p.[Location]))), N''),
    TxnType          = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(100), p.[Transaction Type]))), N''),
    Category         = cat.Category,
    FuelType         = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50), p.[Fuel Type]))), N''),
    Amount           = CAST(CASE WHEN cat.Category = N'Bank Charges' THEN 0 ELSE amt.v END AS decimal(18,2)),
    VAT              = vat.v,
    BankCharges      = CAST(CASE WHEN cat.Category = N'Bank Charges'
                                 THEN CASE WHEN amt.v <> 0 THEN amt.v ELSE bc.v END
                                 ELSE bc.v END AS decimal(18,2)),
    PetrolAmt        = CAST(CASE WHEN cat.Category = N'Petrol' THEN amt.v ELSE 0 END AS decimal(18,2)),
    TollAmt          = CAST(CASE WHEN cat.Category = N'Toll'   THEN amt.v ELSE 0 END AS decimal(18,2)),
    OilAmt           = CAST(CASE WHEN cat.Category = N'Oil'    THEN amt.v ELSE 0 END AS decimal(18,2)),
    OtherAmt         = CAST(CASE WHEN cat.Category = N'Other'  THEN amt.v ELSE 0 END AS decimal(18,2)),
    LineTotal        = CAST(CASE WHEN cat.Category = N'Bank Charges'
                                 THEN CASE WHEN amt.v <> 0 THEN amt.v ELSE bc.v END
                                 ELSE amt.v + bc.v END AS decimal(18,2)),
    Litres           = lit.v,
    Mileage          = km.v,
    Claim            = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50), p.[Claim]))), N''),
    Processed        = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50), p.[Processed]))), N''),
    AccountNumber    = ISNULL(LTRIM(RTRIM(CONVERT(nvarchar(50), p.[Account Number]))), N''),
    [UID]            = ISNULL(CONVERT(nvarchar(100), p.[UID]), N''),
    [Sort]           = p.[Sort]
FROM dbo.[Petrol Details] AS p
CROSS APPLY (SELECT NameClean = LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(200), ISNULL(p.[Name], N'')),
                                 N'  ', N' '), N'  ', N' ')))) AS nm
CROSS APPLY dbo.FPD_fn_ToDate(CONVERT(nvarchar(30), p.[Statement Date], 121)) AS sd
CROSS APPLY (SELECT d = COALESCE((SELECT x.d FROM dbo.FPD_fn_ToDate(CONVERT(nvarchar(30), p.[Date of Transaction], 121)) AS x),
                                 (SELECT y.d FROM dbo.FPD_fn_ToDate(CONVERT(nvarchar(30), p.[Date], 121)) AS y))) AS td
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
                 WHEN ISNULL(lit.v, 0) > 0                                                  THEN N'Petrol'
                 WHEN t.typ LIKE N'%TOLL%'  OR t.typ LIKE N'%E-TAG%' OR t.typ LIKE N'%ETAG%'
                   OR t.loc LIKE N'%TOLL%'  OR t.loc LIKE N'%PLAZA%' OR t.loc LIKE N'%SANRAL%' THEN N'Toll'
                 WHEN t.typ LIKE N'%BANK%'  OR t.typ LIKE N'%CHARGE%' OR t.typ LIKE N'%CARD FEE%'
                   OR t.typ LIKE N'%ADMIN FEE%' OR t.typ LIKE N'%INTEREST%'                 THEN N'Bank Charges'
                 WHEN t.typ LIKE N'%OIL%'   OR t.typ LIKE N'%LUBRIC%'                       THEN N'Oil'
                 WHEN t.typ LIKE N'%PETROL%' OR t.typ LIKE N'%FUEL%' OR t.typ LIKE N'%DIESEL%'
                   OR t.typ LIKE N'%UNLEADED%' OR t.typ LIKE N'%ULP%' OR t.fue <> N''        THEN N'Petrol'
                 ELSE N'Other' END) AS cat
OUTER APPLY (SELECT TOP (1) ud.[Name], ud.[Login], ud.[Department], ud.[Man Name], ud.[Job_Title], ud.[Staff Number]
             FROM dbo.FPD_syn_UserDetails AS ud
             WHERE nm.NameClean <> N''
               AND (    LTRIM(RTRIM(CONVERT(nvarchar(200), ud.[Name])))  COLLATE DATABASE_DEFAULT = nm.NameClean COLLATE DATABASE_DEFAULT
                     OR LTRIM(RTRIM(CONVERT(nvarchar(200), ud.[Login])))  COLLATE DATABASE_DEFAULT = nm.NameClean COLLATE DATABASE_DEFAULT
                     OR LTRIM(RTRIM(CONVERT(nvarchar(200), ud.[Email])))  COLLATE DATABASE_DEFAULT = nm.NameClean COLLATE DATABASE_DEFAULT)
             ORDER BY CASE WHEN UPPER(CONVERT(nvarchar(50), ud.[Status])) IN (N'ACTIVE', N'A', N'1', N'Y', N'YES', N'EMPLOYED') THEN 0 ELSE 1 END,
                      (SELECT e.d FROM dbo.FPD_fn_ToDate(CONVERT(nvarchar(30), ud.[Effective Date], 121)) AS e) DESC) AS u;
GO

IF OBJECT_ID(N'dbo.FPD_vw_001_PetrolDashboard', N'V') IS NULL
    THROW 50003, N'FPD_vw_001_PetrolDashboard was not created - fix the first error above and run the script again.', 1;
GO

/* =====================================================================================
   5. DROPDOWN SOURCE - STATEMENT DATES (newest first via SortKey)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_002_StatementDates
AS
SELECT DISTINCT
    StatementDateKey   = CONVERT(char(10), v.StatementDate, 23),
    StatementDateLabel = CONVERT(nvarchar(20), v.StatementDate, 106),
    SortKey            = 99999999 - CONVERT(int, CONVERT(char(8), v.StatementDate, 112))
FROM dbo.FPD_vw_001_PetrolDashboard AS v
WHERE v.StatementDate IS NOT NULL;
GO

/* =====================================================================================
   6. DROPDOWN SOURCE - DEPARTMENTS ("All" first, then departments, then Unassigned)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_003_Departments
AS
SELECT Department = CONVERT(nvarchar(200), N'All') COLLATE DATABASE_DEFAULT, SortKey = 0
UNION
SELECT DISTINCT Department = LTRIM(RTRIM(CONVERT(nvarchar(200), ud.[Department]))) COLLATE DATABASE_DEFAULT, SortKey = 1
FROM dbo.FPD_syn_UserDetails AS ud
WHERE NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), ud.[Department]))), N'') IS NOT NULL
UNION
SELECT Department = CONVERT(nvarchar(200), N'Unassigned') COLLATE DATABASE_DEFAULT, SortKey = 2;
GO

/* =====================================================================================
   7. LOOKUP STORED PROCEDURE - dbo.FPD_sp_001_DashboardData
   -------------------------------------------------------------------------------------
   @RunToken is written by the "Show data" button as <StatementDate>|<Department>|<ticks>.
   Rows are only returned when the token matches the current filters.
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

    SELECT
        StatementDate = v.StatementDateKey,
        EmpName       = v.EmpName,
        Department    = v.Department,
        ManagerName   = v.ManagerName,
        JobTitle      = v.JobTitle,
        TxnDate       = v.TxnDateKey,
        Location      = v.Location,
        TxnType       = v.TxnType,
        Category      = v.Category,
        FuelType      = v.FuelType,
        Amount        = CONVERT(nvarchar(30), v.Amount),
        VAT           = CONVERT(nvarchar(30), v.VAT),
        BankCharges   = CONVERT(nvarchar(30), v.BankCharges),
        Litres        = CONVERT(nvarchar(30), v.Litres),
        Mileage       = CONVERT(nvarchar(30), v.Mileage),
        Claim         = v.Claim,
        Processed     = v.Processed,
        DeptMatched   = v.DeptMatched
    FROM dbo.FPD_vw_001_PetrolDashboard AS v
    WHERE @ok = 1
      AND v.StatementDate = @d
      AND (@dept IS NULL OR v.Department = @dept COLLATE DATABASE_DEFAULT)
    ORDER BY v.EmpName, v.TxnDate, v.[Sort]
    OPTION (RECOMPILE);
END
GO

/* =====================================================================================
   8. PERMISSIONS - replace LF_FORMS_SQL_LOGIN with the Forms data source login
   -------------------------------------------------------------------------------------
   8.1 Statement database (run here)
   ===================================================================================== */
-- GRANT SELECT  ON dbo.FPD_vw_002_StatementDates TO [LF_FORMS_SQL_LOGIN];
-- GRANT SELECT  ON dbo.FPD_vw_003_Departments    TO [LF_FORMS_SQL_LOGIN];
-- GRANT EXECUTE ON dbo.FPD_sp_001_DashboardData  TO [LF_FORMS_SQL_LOGIN];
/* 8.2 HR database - the views read User_Details across databases, so the Forms login
       also needs read access there (run once):
-- USE [az-san-data-hr];
-- IF USER_ID(N'LF_FORMS_SQL_LOGIN') IS NULL CREATE USER [LF_FORMS_SQL_LOGIN] FOR LOGIN [LF_FORMS_SQL_LOGIN];
-- GRANT SELECT ON dbo.[User_Details] TO [LF_FORMS_SQL_LOGIN];
-- USE [AZ-SAN-DATA-ECM];
*/
/* 8.3 Optional index (only if [Statement Date] is a date/datetime column):
-- CREATE NONCLUSTERED INDEX IX_PetrolDetails_StatementDate ON dbo.[Petrol Details] ([Statement Date]) INCLUDE ([Name], [Amount], [Transaction Type]);
*/
GO

/* =====================================================================================
   9. VALIDATION - review every result set
   ===================================================================================== */
-- 9.1 Source vs view rows (must be equal - department join adds no duplicates)
SELECT Check_9_1 = 'Row counts',
       SourceRows = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       ViewRows   = (SELECT COUNT(*) FROM dbo.FPD_vw_001_PetrolDashboard);

-- 9.2 Statement dates that could not be read (should be 0)
SELECT Check_9_2 = 'Bad statement dates', Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard WHERE StatementDate IS NULL;

-- 9.3 Transaction Type -> Category mapping (nothing important in 'Other')
SELECT Check_9_3 = 'Type mapping', TxnType, Category, Lines = COUNT(*), Amount = SUM(Amount), BankCharges = SUM(BankCharges)
FROM dbo.FPD_vw_001_PetrolDashboard
GROUP BY TxnType, Category
ORDER BY Category, Lines DESC;

-- 9.4 Totals per statement: petrol, toll, oil, bank charges
SELECT Check_9_4 = 'Statement totals', StatementDateKey,
       PetrolTotal = SUM(PetrolAmt),   PetrolCount = SUM(CASE WHEN Category = N'Petrol' THEN 1 ELSE 0 END),
       TollTotal   = SUM(TollAmt),     TollCount   = SUM(CASE WHEN Category = N'Toll'   THEN 1 ELSE 0 END),
       OilTotal    = SUM(OilAmt),      OilCount    = SUM(CASE WHEN Category = N'Oil'    THEN 1 ELSE 0 END),
       BankTotal   = SUM(BankCharges), BankCount   = SUM(CASE WHEN BankCharges <> 0     THEN 1 ELSE 0 END),
       OtherTotal  = SUM(OtherAmt),
       GrandTotal  = SUM(LineTotal),   Litres      = SUM(Litres)
FROM dbo.FPD_vw_001_PetrolDashboard
GROUP BY StatementDateKey
ORDER BY StatementDateKey DESC;

-- 9.5 Names with no department match in User_Details
SELECT Check_9_5 = 'No department match', EmpName, Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard
WHERE DeptMatched = N'N'
GROUP BY EmpName
ORDER BY Lines DESC;

-- 9.6 Dropdown sources
SELECT TOP (12) Check_9_6a = 'Statement dates', * FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey;
SELECT Check_9_6b = 'Departments', * FROM dbo.FPD_vw_003_Departments ORDER BY SortKey, Department;
GO

-- 9.7 Stored procedure tests: first returns rows, second (stale token) returns 0 rows
DECLARE @lastDate nvarchar(30) = (SELECT TOP (1) StatementDateKey FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey);
DECLARE @tok nvarchar(300) = @lastDate + N'|All|123';
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = @tok;
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = N'stale';
GO

PRINT N'FPD v1.1 build complete - review the validation result sets.';
GO
