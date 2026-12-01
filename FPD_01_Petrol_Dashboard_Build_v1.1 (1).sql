/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  SQL build script  v1.1
   Laserfiche Forms 12 (Classic Designer) dashboard data layer
   -------------------------------------------------------------------------------------
   v1.1 FIX - Msg 5313 "Synonym 'dbo.FPD_syn_UserDetails' refers to an invalid object"
     * The synonym is REMOVED. It pointed at dbo.User_Details, which does not exist in
       this database (and Azure SQL cannot point synonyms at another database).
     * Replaced by an auto-built view dbo.FPD_vw_000_UserDetails that looks for the
       user table in this order:
         1. dbo.User_Details / dbo.[User Details] / dbo.UserDetails (table, view or
            Elastic Query external table) in THIS database
         2. The same names in any other schema in THIS database
         3. Fallback: local table dbo.FPD_002_UserDetails (created empty if needed)
     * Missing columns are replaced with NULL, so the view never fails to bind.
     * The dashboard always builds. If the fallback is used, every line shows
       Department = 'Unassigned' until you load dbo.FPD_002_UserDetails (section 1C)
       or create the Elastic Query external table (section 1D, optional).
   -------------------------------------------------------------------------------------
   Source 1 : dbo.[Petrol Details]   (statement lines - petrol, toll, oil, bank charges)
   Source 2 : User details           (Department, Manager, Job Title) - see above
   Objects created (all safe to re-run):
     0. dbo.FPD_002_UserDetails             fallback user table (only if no source found)
     1. dbo.FPD_vw_000_UserDetails          normalised user details (auto-built)
     2. dbo.FPD_fn_ToDecimal                inline TVF - safe text/number -> decimal(18,2)
     3. dbo.FPD_fn_ToDate                   inline TVF - safe text/date   -> date
     4. dbo.FPD_vw_001_PetrolDashboard      cleaned + categorised + department joined
     5. dbo.FPD_vw_002_StatementDates       dropdown source for Statement Date filter
     6. dbo.FPD_vw_003_Departments          dropdown source for Department filter
     7. dbo.FPD_sp_001_DashboardData        lookup stored procedure (hidden table)
     8. Permissions
     9. Validation queries
   Run order : run the WHOLE script in SSMS while connected to the database that
               holds dbo.[Petrol Details] (AZ-SAN-DATA-ECM).
   Requires  : SQL Server 2016 SP1+ or Azure SQL Database
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

/* =====================================================================================
   PRE-CHECK - stop the script if [Petrol Details] is not in this database
   ===================================================================================== */
IF OBJECT_ID(N'dbo.[Petrol Details]') IS NULL
BEGIN
    DECLARE @db sysname = DB_NAME();
    RAISERROR(N'dbo.[Petrol Details] not found in database [%s]. Connect SSMS to the statement database (AZ-SAN-DATA-ECM) and run again. Script stopped.', 16, 1, @db);
    SET NOEXEC ON;
END
GO

/* Remove the v1.0 synonym - it is no longer used */
IF OBJECT_ID(N'dbo.FPD_syn_UserDetails', N'SN') IS NOT NULL
    DROP SYNONYM dbo.FPD_syn_UserDetails;
GO

/* =====================================================================================
   1A. FIND THE USER DETAILS SOURCE AND BUILD dbo.FPD_vw_000_UserDetails
   ===================================================================================== */
DECLARE @objId int, @src nvarchar(400), @sql nvarchar(max), @sel nvarchar(max) = N'';

-- 1) dbo schema, known names (table / view / external table)
SELECT TOP (1) @objId = o.object_id,
               @src   = QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name)
FROM sys.objects AS o
WHERE o.type IN ('U', 'V', 'ET')
  AND o.name IN (N'User_Details', N'User Details', N'UserDetails')
ORDER BY CASE WHEN o.schema_id = SCHEMA_ID(N'dbo') THEN 0 ELSE 1 END,   -- dbo first, then any schema
         CASE o.name WHEN N'User_Details' THEN 0 WHEN N'User Details' THEN 1 ELSE 2 END;

-- 2) Fallback - local table
IF @objId IS NULL
BEGIN
    IF OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U') IS NULL
        CREATE TABLE dbo.FPD_002_UserDetails
        (
            UserDetailID  int IDENTITY(1,1) NOT NULL CONSTRAINT PK_FPD_002_UserDetails PRIMARY KEY,
            [Name]        nvarchar(200) NULL,
            [Login]       nvarchar(200) NULL,
            [Email]       nvarchar(200) NULL,
            [Department]  nvarchar(200) NULL,
            [Man Name]    nvarchar(200) NULL,
            [Job_Title]   nvarchar(200) NULL,
            [Staff Number] nvarchar(50) NULL,
            [Status]      nvarchar(50)  NULL CONSTRAINT DF_FPD_002_Status DEFAULT (N'Active'),
            [Effective Date] date       NULL
        );
    SELECT @objId = OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U'),
           @src   = N'[dbo].[FPD_002_UserDetails]';
    PRINT N'WARNING: No User_Details table found in ' + DB_NAME()
        + N'. Using fallback dbo.FPD_002_UserDetails (load it - see section 1C). Departments show "Unassigned" until then.';
END
ELSE
    PRINT N'User details source: ' + @src;

-- 3) Map target columns -> first matching source column (missing = NULL)
DECLARE @map TABLE (TargetCol sysname, Pri int, Candidate sysname, Kind char(1));   -- Kind: T = text, D = date
INSERT @map (TargetCol, Pri, Candidate, Kind) VALUES
 (N'Name',          1, N'Name',          'T'), (N'Name',          2, N'Full Name',    'T'), (N'Name',  3, N'FullName',  'T'), (N'Name', 4, N'Employee Name', 'T'),
 (N'Login',         1, N'Login',         'T'), (N'Login',         2, N'UserName',     'T'), (N'Login', 3, N'Username',  'T'),
 (N'Email',         1, N'Email',         'T'), (N'Email',         2, N'E-mail',       'T'), (N'Email', 3, N'Email Address', 'T'),
 (N'Department',    1, N'Department',    'T'), (N'Department',    2, N'Dept',         'T'), (N'Department', 3, N'Division', 'T'),
 (N'ManName',       1, N'Man Name',      'T'), (N'ManName',       2, N'Manager Name', 'T'), (N'ManName', 3, N'ManagerName', 'T'), (N'ManName', 4, N'Manager', 'T'),
 (N'JobTitle',      1, N'Job_Title',     'T'), (N'JobTitle',      2, N'Job Title',    'T'), (N'JobTitle', 3, N'JobTitle', 'T'),
 (N'StaffNumber',   1, N'Staff Number',  'T'), (N'StaffNumber',   2, N'StaffNumber',  'T'), (N'StaffNumber', 3, N'Employee Number', 'T'),
 (N'Status',        1, N'Status',        'T'), (N'Status',        2, N'Employee Status', 'T'),
 (N'EffectiveDate', 1, N'Effective Date','D'), (N'EffectiveDate', 2, N'EffectiveDate', 'D'), (N'EffectiveDate', 3, N'Start Date', 'D');

DECLARE @targets TABLE (Ord int, TargetCol sysname, Kind char(1), Len int);
INSERT @targets VALUES (1,N'Name','T',200),(2,N'Login','T',200),(3,N'Email','T',200),(4,N'Department','T',200),
                       (5,N'ManName','T',200),(6,N'JobTitle','T',200),(7,N'StaffNumber','T',50),(8,N'Status','T',50),
                       (9,N'EffectiveDate','D',0);

DECLARE @i int = 1, @t sysname, @k char(1), @len int, @col sysname, @expr nvarchar(max);
WHILE @i <= 9
BEGIN
    SELECT @t = TargetCol, @k = Kind, @len = Len FROM @targets WHERE Ord = @i;
    SET @col = NULL;
    SELECT TOP (1) @col = m.Candidate
    FROM @map AS m
    JOIN sys.columns AS c ON c.object_id = @objId AND c.name = m.Candidate
    WHERE m.TargetCol = @t
    ORDER BY m.Pri;

    IF @col IS NULL
        SET @expr = CASE @k WHEN 'D' THEN N'CAST(NULL AS date)'
                            ELSE N'CAST(NULL AS nvarchar(' + CAST(@len AS nvarchar(10)) + N'))' END;
    ELSE IF @k = 'D'
        SET @expr = N'COALESCE(TRY_CONVERT(date, CONVERT(nvarchar(30), s.' + QUOTENAME(@col) + N', 121), 121), '
                  + N'TRY_CONVERT(date, CONVERT(nvarchar(30), s.' + QUOTENAME(@col) + N'), 103), '
                  + N'TRY_CONVERT(date, CONVERT(nvarchar(30), s.' + QUOTENAME(@col) + N')))';
    ELSE
        SET @expr = N'NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(' + CAST(@len AS nvarchar(10)) + N'), s.' + QUOTENAME(@col)
                  + N'))) COLLATE DATABASE_DEFAULT, N'''')';

    IF @col IS NULL PRINT N'  Column not found for ' + @t + N' -> NULL';
    SET @sel += CASE WHEN @i = 1 THEN N'' ELSE N',' + CHAR(13) + CHAR(10) END
              + N'    ' + QUOTENAME(@t) + N' = ' + @expr;
    SET @i += 1;
END

SET @sql = N'CREATE OR ALTER VIEW dbo.FPD_vw_000_UserDetails' + CHAR(13) + CHAR(10)
         + N'AS' + CHAR(13) + CHAR(10)
         + N'/* Auto-built by FPD_01 v1.1 - source: ' + @src + N' */' + CHAR(13) + CHAR(10)
         + N'SELECT' + CHAR(13) + CHAR(10) + @sel + N',' + CHAR(13) + CHAR(10)
         + N'    [UD_Source] = CAST(N''' + REPLACE(@src, N'''', N'''''') + N''' AS nvarchar(400))' + CHAR(13) + CHAR(10)
         + N'FROM ' + @src + N' AS s;';
EXEC sys.sp_executesql @sql;
PRINT N'dbo.FPD_vw_000_UserDetails created.';
GO

/* =====================================================================================
   1C. FALLBACK ONLY - load dbo.FPD_002_UserDetails (if section 1A printed a WARNING)
   Export Name, Login, Email, Department, Manager, Job Title, Staff Number from the HR
   database and insert here (or use the SSMS Import Flat File wizard). Example:
   ===================================================================================== */
-- INSERT dbo.FPD_002_UserDetails ([Name],[Login],[Email],[Department],[Man Name],[Job_Title],[Staff Number],[Status],[Effective Date])
-- VALUES (N'August Frauenstein', N'DZA\afrauenstein', N'august.frauenstein@dza.kyocera.com', N'ECM', N'Yunus Docrat', N'Content Solutions Supervisor', N'', N'Active', '2026-01-01');
GO

/* =====================================================================================
   1D. OPTIONAL - LIVE LINK TO THE HR DATABASE ON AZURE SQL (Elastic Query)
   Use instead of 1C. Creates an EXTERNAL TABLE called dbo.User_Details in THIS database,
   then re-run the WHOLE script - section 1A will pick it up automatically.
   * Password must be complex: 8+ chars, upper, lower, number and symbol (Msg 40632).
   * HR_READER_LOGIN must exist in the HR database with SELECT on dbo.User_Details.
   * Column list must match the HR table exactly (names + compatible types).
   ===================================================================================== */
-- IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = N'##MS_DatabaseMasterKey##')
--     CREATE MASTER KEY ENCRYPTION BY PASSWORD = N'Kdza#Fpd2026!MasterKey';
-- IF NOT EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'FPD_HR_Cred')
--     CREATE DATABASE SCOPED CREDENTIAL FPD_HR_Cred WITH IDENTITY = N'HR_READER_LOGIN', SECRET = N'<HR_READER_PASSWORD>';
-- IF NOT EXISTS (SELECT 1 FROM sys.external_data_sources WHERE name = N'FPD_HR_Source')
--     CREATE EXTERNAL DATA SOURCE FPD_HR_Source WITH
--     (TYPE = RDBMS, LOCATION = N'<yourserver>.database.windows.net', DATABASE_NAME = N'az-san-data-hr', CREDENTIAL = FPD_HR_Cred);
-- IF OBJECT_ID(N'dbo.User_Details') IS NULL
--     CREATE EXTERNAL TABLE dbo.User_Details
--     ( [Name] nvarchar(200) NULL, [Login] nvarchar(200) NULL, [Email] nvarchar(200) NULL,
--       [Department] nvarchar(200) NULL, [Man Name] nvarchar(200) NULL, [Job_Title] nvarchar(200) NULL,
--       [Staff Number] nvarchar(50) NULL, [Status] nvarchar(50) NULL, [Effective Date] date NULL )
--     WITH (DATA_SOURCE = FPD_HR_Source, SCHEMA_NAME = N'dbo', OBJECT_NAME = N'User_Details');
GO

/* =====================================================================================
   2. HELPER - TEXT / NUMBER TO DECIMAL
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
    FROM (SELECT s = REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(ISNULL(@v, N''))),
                       N'R', N''), N' ', N''), NCHAR(160), N''), N'ZA', N'')) AS c;
GO

/* =====================================================================================
   3. HELPER - TEXT / DATE TO DATE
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
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_001_PetrolDashboard
AS
SELECT
    StatementDate    = sd.d,
    StatementDateKey = CONVERT(char(10), sd.d, 23),
    StatementYear    = YEAR(sd.d),
    StatementMonth   = DATENAME(MONTH, sd.d),
    EmpName          = nm.NameClean,
    Department       = COALESCE(u.Department, N'Unassigned'),
    ManagerName      = ISNULL(u.ManName, N''),
    JobTitle         = ISNULL(u.JobTitle, N''),
    StaffNumber      = ISNULL(u.StaffNumber, N''),
    EmpLogin         = ISNULL(u.[Login], N''),
    DeptMatched      = CASE WHEN u.[Name] IS NULL AND u.[Login] IS NULL AND u.Email IS NULL THEN N'N' ELSE N'Y' END,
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
                                 N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS nm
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
                 WHEN ISNULL(lit.v, 0) > 0                                              THEN N'Petrol'
                 WHEN t.typ LIKE N'%TOLL%'  OR t.typ LIKE N'%E-TAG%' OR t.typ LIKE N'%ETAG%'
                   OR t.loc LIKE N'%TOLL%'  OR t.loc LIKE N'%PLAZA%' OR t.loc LIKE N'%SANRAL%' THEN N'Toll'
                 WHEN t.typ LIKE N'%BANK%'  OR t.typ LIKE N'%CHARGE%' OR t.typ LIKE N'%CARD FEE%'
                   OR t.typ LIKE N'%ADMIN FEE%' OR t.typ LIKE N'%INTEREST%'                 THEN N'Bank Charges'
                 WHEN t.typ LIKE N'%OIL%'   OR t.typ LIKE N'%LUBRIC%'                       THEN N'Oil'
                 WHEN t.typ LIKE N'%PETROL%' OR t.typ LIKE N'%FUEL%' OR t.typ LIKE N'%DIESEL%'
                   OR t.typ LIKE N'%UNLEADED%' OR t.typ LIKE N'%ULP%' OR t.fue <> N''        THEN N'Petrol'
                 ELSE N'Other' END) AS cat
OUTER APPLY (SELECT TOP (1) ud.[Name], ud.[Login], ud.Email, ud.Department, ud.ManName, ud.JobTitle, ud.StaffNumber
             FROM dbo.FPD_vw_000_UserDetails AS ud
             WHERE nm.NameClean <> N''
               AND (   ud.[Name]  = nm.NameClean
                    OR ud.[Login] = nm.NameClean
                    OR ud.Email   = nm.NameClean)
             ORDER BY CASE WHEN UPPER(ISNULL(ud.[Status], N'ACTIVE')) IN (N'ACTIVE', N'A', N'1', N'Y', N'YES', N'EMPLOYED') THEN 0 ELSE 1 END,
                      ud.EffectiveDate DESC) AS u;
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
   6. DROPDOWN SOURCE - DEPARTMENTS ("All" first, then user departments, then any
      department seen on statements, then Unassigned)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_003_Departments
AS
SELECT Department = N'All', SortKey = 0
UNION
SELECT DISTINCT Department = ud.Department, SortKey = 1
FROM dbo.FPD_vw_000_UserDetails AS ud
WHERE ud.Department IS NOT NULL
UNION
SELECT Department = N'Unassigned', SortKey = 2;
GO

/* =====================================================================================
   7. LOOKUP STORED PROCEDURE - dbo.FPD_sp_001_DashboardData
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
      AND (@dept IS NULL OR v.Department = @dept)
    ORDER BY v.EmpName, v.TxnDate, v.[Sort]
    OPTION (RECOMPILE);
END
GO

/* =====================================================================================
   8. PERMISSIONS - replace [LF_FORMS_SQL_LOGIN] with the Forms data source user
   ===================================================================================== */
-- GRANT SELECT  ON dbo.FPD_vw_002_StatementDates TO [LF_FORMS_SQL_LOGIN];
-- GRANT SELECT  ON dbo.FPD_vw_003_Departments    TO [LF_FORMS_SQL_LOGIN];
-- GRANT EXECUTE ON dbo.FPD_sp_001_DashboardData  TO [LF_FORMS_SQL_LOGIN];
GO

/* =====================================================================================
   9. VALIDATION
   ===================================================================================== */
-- 9.0 Which user-details source is in use, and how many rows it has
SELECT TOP (1) UD_Source, UserRows = COUNT(*) OVER () FROM dbo.FPD_vw_000_UserDetails;
SELECT UD_Source = N'(empty - load dbo.FPD_002_UserDetails or set up section 1D)'
WHERE NOT EXISTS (SELECT 1 FROM dbo.FPD_vw_000_UserDetails);

-- 9.1 Row counts: source vs view (must be equal)
SELECT SourceRows = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       ViewRows   = (SELECT COUNT(*) FROM dbo.FPD_vw_001_PetrolDashboard);

-- 9.2 Unreadable Statement Dates
SELECT BadStatementDates = COUNT(*) FROM dbo.FPD_vw_001_PetrolDashboard WHERE StatementDate IS NULL;

-- 9.3 Transaction Type -> Category mapping
SELECT TxnType, Category, Lines = COUNT(*), Amount = SUM(Amount), BankCharges = SUM(BankCharges)
FROM dbo.FPD_vw_001_PetrolDashboard
GROUP BY TxnType, Category
ORDER BY Category, Lines DESC;

-- 9.4 Totals per statement
SELECT StatementDateKey,
       PetrolTotal = SUM(PetrolAmt),  PetrolCount = SUM(CASE WHEN Category = N'Petrol' THEN 1 ELSE 0 END),
       TollTotal   = SUM(TollAmt),    TollCount   = SUM(CASE WHEN Category = N'Toll'   THEN 1 ELSE 0 END),
       OilTotal    = SUM(OilAmt),     OilCount    = SUM(CASE WHEN Category = N'Oil'    THEN 1 ELSE 0 END),
       BankTotal   = SUM(BankCharges),BankCount   = SUM(CASE WHEN BankCharges <> 0     THEN 1 ELSE 0 END),
       GrandTotal  = SUM(LineTotal),  Litres      = SUM(Litres)
FROM dbo.FPD_vw_001_PetrolDashboard
GROUP BY StatementDateKey
ORDER BY StatementDateKey DESC;

-- 9.5 Names with NO department match
SELECT EmpName, Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard
WHERE DeptMatched = N'N'
GROUP BY EmpName
ORDER BY Lines DESC;

-- 9.6 Stored procedure tests
DECLARE @lastDate nvarchar(30) = (SELECT TOP (1) StatementDateKey FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey);
DECLARE @tok nvarchar(300) = ISNULL(@lastDate, N'') + N'|All|123';
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = @tok;      -- returns rows
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = N'stale';  -- returns 0 rows
GO

SET NOEXEC OFF;
GO
