/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  SQL build script  v1.3  (Azure SQL Database)
   Run on the statement database (the one holding dbo.[Petrol Details]).
   -------------------------------------------------------------------------------------
   v1.3 - one file, passwords filled in, ALWAYS builds every table / view / procedure
     - Local table dbo.FPD_UserDetails holds User_Details (department cross lookup)
     - HR link to [az-san-data-hr] is controlled by ONE setting: @HrServer (section 1)
         blank  -> link skipped, dashboard still builds (departments = Unassigned)
         filled -> link created and FPD_UserDetails loaded automatically
     - Passwords (match PART A at the bottom of this file):
         fpd_hr_reader : eT$3--Z6YF!B6Pq1ZIzC3$1B
         master key    : Pdy6V#z6tbJgVIG=zufTqdoR
     - Script stops only if dbo.[Petrol Details] is not in the connected database

   Objects created (safe to re-run)
     dbo.FPD_UserDetails                 table   local copy of User_Details
     dbo.FPD_ext_HR_UserDetails          external table -> az-san-data-hr (only if @HrServer set)
     dbo.FPD_sp_000_RefreshUserDetails   proc    refresh local copy from the HR link
     dbo.FPD_syn_UserDetails             synonym -> dbo.FPD_UserDetails
     dbo.FPD_fn_ToDecimal / FPD_fn_ToDate helpers
     dbo.FPD_vw_001_PetrolDashboard      view    main view (categories + department)
     dbo.FPD_vw_002_StatementDates       view    Statement Date dropdown
     dbo.FPD_vw_003_Departments          view    Department dropdown
     dbo.FPD_sp_001_DashboardData        proc    Forms lookup procedure

   Steps
     1. Run PART A (bottom of this file) on [az-san-data-hr] - once.
     2. Set @HrServer in section 1 (SELECT @@SERVERNAME on az-san-data-hr).
     3. Run this whole file on the statement database.
   ===================================================================================== */

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET NOEXEC OFF;
GO

/* =====================================================================================
   0. PRE-CHECK
   ===================================================================================== */
PRINT N'FPD: connected to database [' + DB_NAME() + N'] on server [' + @@SERVERNAME + N']';
IF OBJECT_ID(N'dbo.[Petrol Details]') IS NULL
BEGIN
    DECLARE @hint nvarchar(1000) = N'';
    SELECT @hint = @hint + N' Found: [' + SCHEMA_NAME(schema_id) + N'].[' + name + N'];'
    FROM sys.objects WHERE type IN ('U','V','SN') AND name LIKE N'%Petrol%';
    DECLARE @msg nvarchar(2000) = N'dbo.[Petrol Details] not found in database [' + DB_NAME()
        + N']. Connect to the statement database and run again.'
        + CASE WHEN @hint = N'' THEN N' No Petrol tables in this database.' ELSE @hint END
        + N' Script stopped - nothing was created.';
    RAISERROR(@msg, 16, 1);
    SET NOEXEC ON;
END
GO

/* =====================================================================================
   1. HR LINK (Elastic Query) - SET @HrServer BELOW
   -------------------------------------------------------------------------------------
   @HrServer = logical server of az-san-data-hr, WITHOUT .database.windows.net
               e.g. N'kdza-sql01'   (run SELECT @@SERVERNAME on az-san-data-hr)
   Leave blank to skip the link - every dashboard object is still created.
   ===================================================================================== */
DECLARE @HrServer   sysname       = N'';                       -- <<< SET THIS
DECLARE @HrDatabase sysname       = N'az-san-data-hr';
DECLARE @HrUser     sysname       = N'fpd_hr_reader';
DECLARE @HrPassword nvarchar(128) = N'eT$3--Z6YF!B6Pq1ZIzC3$1B';
DECLARE @MkPassword nvarchar(128) = N'Pdy6V#z6tbJgVIG=zufTqdoR';

BEGIN TRY
    IF OBJECT_ID(N'dbo.FPD_ext_HR_UserDetails') IS NOT NULL
        DROP EXTERNAL TABLE dbo.FPD_ext_HR_UserDetails;
    IF EXISTS (SELECT 1 FROM sys.external_data_sources WHERE name = N'FPD_HR_Source')
        DROP EXTERNAL DATA SOURCE FPD_HR_Source;
    IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'FPD_HR_Credential')
        DROP DATABASE SCOPED CREDENTIAL FPD_HR_Credential;

    IF LTRIM(RTRIM(@HrServer)) = N''
        RAISERROR(N'FPD WARNING: @HrServer is blank - HR link skipped. Dashboard objects will still be created.', 10, 1) WITH NOWAIT;
    ELSE
    BEGIN
        SET @HrServer = REPLACE(REPLACE(@HrServer, N'tcp:', N''), N'.database.windows.net', N'');

        IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = N'##MS_DatabaseMasterKey##')
            EXEC (N'CREATE MASTER KEY ENCRYPTION BY PASSWORD = ''' + @MkPassword + N''';');

        EXEC (N'CREATE DATABASE SCOPED CREDENTIAL FPD_HR_Credential WITH IDENTITY = ''' + @HrUser
              + N''', SECRET = ''' + @HrPassword + N''';');

        EXEC (N'CREATE EXTERNAL DATA SOURCE FPD_HR_Source WITH (TYPE = RDBMS, LOCATION = '''
              + @HrServer + N'.database.windows.net'', DATABASE_NAME = ''' + @HrDatabase
              + N''', CREDENTIAL = FPD_HR_Credential);');

        EXEC (N'CREATE EXTERNAL TABLE dbo.FPD_ext_HR_UserDetails (
                  [Name] nvarchar(255) NULL, [Login] nvarchar(255) NULL, [Department] nvarchar(255) NULL,
                  [Manager] nvarchar(255) NULL, [Job_Title] nvarchar(255) NULL, [Man Name] nvarchar(255) NULL,
                  [Staff Number] nvarchar(100) NULL, [SAP NUMBER] nvarchar(100) NULL, [Status] nvarchar(100) NULL,
                  [Effective Date] nvarchar(30) NULL, [Email] nvarchar(255) NULL)
              WITH (DATA_SOURCE = FPD_HR_Source, SCHEMA_NAME = N''dbo'', OBJECT_NAME = N''FPD_vw_HR_UserDetails'');');

        PRINT N'FPD: HR link created -> ' + @HrServer + N'.database.windows.net / ' + @HrDatabase;
    END
END TRY
BEGIN CATCH
    DECLARE @e nvarchar(2048) = N'FPD WARNING: HR link not created - ' + ERROR_MESSAGE() + N' | Dashboard objects will still be created.';
    RAISERROR(@e, 10, 1) WITH NOWAIT;
END CATCH
GO

/* =====================================================================================
   2. LOCAL CACHE TABLE + REFRESH PROCEDURE
   ===================================================================================== */
IF OBJECT_ID(N'dbo.FPD_UserDetails', N'U') IS NULL
CREATE TABLE dbo.FPD_UserDetails (
    RowID            int IDENTITY(1,1) NOT NULL CONSTRAINT PK_FPD_UserDetails PRIMARY KEY,
    [Name]           nvarchar(255) NULL,
    [Login]          nvarchar(255) NULL,
    [Department]     nvarchar(255) NULL,
    [Manager]        nvarchar(255) NULL,
    [Job_Title]      nvarchar(255) NULL,
    [Man Name]       nvarchar(255) NULL,
    [Staff Number]   nvarchar(100) NULL,
    [SAP NUMBER]     nvarchar(100) NULL,
    [Status]         nvarchar(100) NULL,
    [Effective Date] nvarchar(30)  NULL,
    [Email]          nvarchar(255) NULL,
    LoadedAt         datetime2(0)  NOT NULL CONSTRAINT DF_FPD_UserDetails_LoadedAt DEFAULT SYSDATETIME() );
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_FPD_UserDetails_Name' AND object_id = OBJECT_ID(N'dbo.FPD_UserDetails'))
    CREATE INDEX IX_FPD_UserDetails_Name ON dbo.FPD_UserDetails ([Name]) INCLUDE ([Department], [Status]);
GO

CREATE OR ALTER PROCEDURE dbo.FPD_sp_000_RefreshUserDetails
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    -- Read remote first: if the link fails, the existing cache is left untouched
    IF OBJECT_ID(N'dbo.FPD_ext_HR_UserDetails') IS NULL
    BEGIN
        RAISERROR(N'FPD: HR link not set up (@HrServer blank) - local User_Details copy not refreshed.', 10, 1);
        RETURN;
    END
    CREATE TABLE #hr ([Name] nvarchar(255), [Login] nvarchar(255), [Department] nvarchar(255), [Manager] nvarchar(255),
                      [Job_Title] nvarchar(255), [Man Name] nvarchar(255), [Staff Number] nvarchar(100),
                      [SAP NUMBER] nvarchar(100), [Status] nvarchar(100), [Effective Date] nvarchar(30), [Email] nvarchar(255));
    EXEC (N'INSERT INTO #hr SELECT [Name],[Login],[Department],[Manager],[Job_Title],[Man Name],[Staff Number],
           [SAP NUMBER],[Status],[Effective Date],[Email] FROM dbo.FPD_ext_HR_UserDetails;');

    IF NOT EXISTS (SELECT 1 FROM #hr)
    BEGIN
        RAISERROR(N'FPD: remote User_Details returned 0 rows - cache not replaced.', 16, 1);
        RETURN;
    END

    BEGIN TRAN;
        DELETE FROM dbo.FPD_UserDetails;
        INSERT INTO dbo.FPD_UserDetails ([Name], [Login], [Department], [Manager], [Job_Title], [Man Name],
                                         [Staff Number], [SAP NUMBER], [Status], [Effective Date], [Email])
        SELECT [Name], [Login], [Department], [Manager], [Job_Title], [Man Name],
               [Staff Number], [SAP NUMBER], [Status], [Effective Date], [Email]
        FROM #hr;
    COMMIT;
END
GO

/* Synonym kept for compatibility - now points to the local cache */
IF OBJECT_ID(N'dbo.FPD_syn_UserDetails', N'SN') IS NOT NULL
    DROP SYNONYM dbo.FPD_syn_UserDetails;
GO
CREATE SYNONYM dbo.FPD_syn_UserDetails FOR dbo.FPD_UserDetails;
GO
SELECT TOP (5) SynonymTest = 'OK', [Name], [Department], [Status] FROM dbo.FPD_syn_UserDetails;
GO

/* Load the local copy now (warning only if the HR link is not available) */
BEGIN TRY
    EXEC dbo.FPD_sp_000_RefreshUserDetails;
    DECLARE @n int = (SELECT COUNT(*) FROM dbo.FPD_UserDetails);
    PRINT N'FPD: User_Details cache loaded - ' + CONVERT(nvarchar(20), @n) + N' rows.';
END TRY
BEGIN CATCH
    DECLARE @m nvarchar(2048) = N'FPD WARNING: HR link failed - ' + ERROR_MESSAGE()
        + N' | The dashboard objects are still created; departments show as Unassigned until the link works.'
        + N' Set @HrServer in section 1 (SELECT @@SERVERNAME on az-san-data-hr) and run the file again.';
    RAISERROR(@m, 10, 1) WITH NOWAIT;   -- severity 10 = warning, script continues
END CATCH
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
BEGIN
    RAISERROR(N'FPD_vw_001_PetrolDashboard was not created - fix the first error above and run again. Script stopped.', 16, 1);
    SET NOEXEC ON;
END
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

    -- Refresh the User_Details cache when older than 60 minutes (dashboard still runs if this fails)
    IF @RunToken IS NOT NULL
       AND ISNULL((SELECT MAX(LoadedAt) FROM dbo.FPD_UserDetails), '19000101') < DATEADD(MINUTE, -60, SYSDATETIME())
    BEGIN TRY
        EXEC dbo.FPD_sp_000_RefreshUserDetails;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
    END CATCH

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
   8. PERMISSIONS - replace LF_FORMS_SQL_LOGIN with the Forms data source user
   The Forms user does NOT need access to az-san-data-hr - the procedures read the HR
   data through the scoped credential (ownership chaining via dbo).
   ===================================================================================== */
-- GRANT SELECT  ON dbo.FPD_vw_002_StatementDates     TO [LF_FORMS_SQL_LOGIN];
-- GRANT SELECT  ON dbo.FPD_vw_003_Departments        TO [LF_FORMS_SQL_LOGIN];
-- GRANT EXECUTE ON dbo.FPD_sp_001_DashboardData      TO [LF_FORMS_SQL_LOGIN];
-- GRANT EXECUTE ON dbo.FPD_sp_000_RefreshUserDetails TO [LF_FORMS_SQL_LOGIN];   -- optional, for a Workflow refresh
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

-- 9.8 Cache status
SELECT Check_9_8 = 'User_Details cache', CacheRows = COUNT(*), LoadedAt = MAX(LoadedAt) FROM dbo.FPD_UserDetails;
GO

PRINT N'FPD v1.3 build complete - review the validation result sets.';
GO
SET NOEXEC OFF;   -- always last: re-enables execution if the script was stopped
GO

/* #####################################################################################
   PART A - RUN ONCE ON [az-san-data-hr]
   Copy everything between the ##### lines into a NEW query window connected to
   az-san-data-hr and run it (Azure SQL cannot switch database with USE).
   #####################################################################################

/ * =====================================================================================
   FPD - PART A  |  Run ONCE on database  [az-san-data-hr]   (Azure SQL Database)
   -------------------------------------------------------------------------------------
   Azure SQL Database cannot use 3-part names (error 40515), so the statement database
   reads User_Details through Elastic Query. This script creates:
     1. dbo.FPD_vw_HR_UserDetails   - fixed-type view over User_Details (all nvarchar)
     2. fpd_hr_reader               - contained read-only user used by the remote link
   Before running: replace  eT$3--Z6YF!B6Pq1ZIzC3$1B  (use the same value in Part B).
   ===================================================================================== * /
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID(N'dbo.User_Details') IS NULL
    THROW 50010, N'dbo.User_Details not found - make sure SSMS is connected to [az-san-data-hr].', 1;
GO

/ * 1. Fixed-type view - the external table in Part B matches these types exactly * /
CREATE OR ALTER VIEW dbo.FPD_vw_HR_UserDetails
AS
SELECT
    [Name]          = CONVERT(nvarchar(255), LTRIM(RTRIM(CONVERT(nvarchar(255), [Name])))),
    [Login]         = CONVERT(nvarchar(255), [Login]),
    [Department]    = CONVERT(nvarchar(255), LTRIM(RTRIM(CONVERT(nvarchar(255), [Department])))),
    [Manager]       = CONVERT(nvarchar(255), [Manager]),
    [Job_Title]     = CONVERT(nvarchar(255), [Job_Title]),
    [Man Name]      = CONVERT(nvarchar(255), [Man Name]),
    [Staff Number]  = CONVERT(nvarchar(100), [Staff Number]),
    [SAP NUMBER]    = CONVERT(nvarchar(100), [SAP NUMBER]),
    [Status]        = CONVERT(nvarchar(100), [Status]),
    [Effective Date]= CONVERT(nvarchar(30),  [Effective Date], 121),
    [Email]         = CONVERT(nvarchar(255), [Email])
FROM dbo.User_Details;
GO

/ * 2. Read-only contained user for the remote link * /
IF USER_ID(N'fpd_hr_reader') IS NOT NULL
    ALTER USER [fpd_hr_reader] WITH PASSWORD = N'eT$3--Z6YF!B6Pq1ZIzC3$1B';   -- re-run safe: keeps Part B in sync
IF USER_ID(N'fpd_hr_reader') IS NULL
    CREATE USER [fpd_hr_reader] WITH PASSWORD = N'eT$3--Z6YF!B6Pq1ZIzC3$1B';
GO
GRANT SELECT ON dbo.FPD_vw_HR_UserDetails TO [fpd_hr_reader];
GO

/ * Test * /
SELECT TOP (5) PartA_Test = 'OK', * FROM dbo.FPD_vw_HR_UserDetails;
GO

   ##################################################################################### */
