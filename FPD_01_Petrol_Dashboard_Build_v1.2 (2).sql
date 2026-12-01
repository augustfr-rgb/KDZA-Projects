/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  SQL build script  v1.2
   Laserfiche Forms 12 (Classic Designer) dashboard data layer
   -------------------------------------------------------------------------------------
   RUN ORDER
     1. FPD_00_HR_Setup.sql                  on  az-san-data-hr
     2. THIS SCRIPT (whole file)             on  AZ-SAN-DATA-ECM  (holds [Petrol Details])

   v1.2 CHANGES
     * Departments now come from az-san-data-hr via an Azure SQL Elastic Query
       external table (dbo.FPD_ext_HR_UserDetails). Synonyms cannot cross databases
       on Azure SQL - that was the Msg 5313 error.
     * HR data is cached locally in dbo.FPD_002_UserDetails and refreshed
       automatically (every 12 h, on "Show data") by dbo.FPD_sp_002_RefreshUserDetails.
       If the HR link is down, the last good cache is kept - the dashboard never breaks.
     * STATEMENT DATE DROPDOWN FIX
         - dbo.FPD_vw_002_StatementDates no longer depends on the department join
           (it was empty because FPD_vw_001 failed to bind).
         - New dbo.FPD_vw_000_PetrolSource reads Statement Date from ANY column type:
           date/datetime, text (yyyy-mm-dd, dd/mm/yyyy, dd-mm-yyyy, 31 Oct 2026,
           "October 2026", yyyymmdd) and Excel serial numbers (e.g. 46326).
         - Key returned as nvarchar(10) yyyy-mm-dd.
     * Name match: exact Name / Login / Email first, then Initial + Surname fallback.

   Objects (all safe to re-run):
     1. FPD_HR_Cred / FPD_HR_Source / dbo.FPD_ext_HR_UserDetails  (Elastic Query link)
     2. dbo.FPD_002_UserDetails             local HR cache
     3. dbo.FPD_fn_ToDecimal / dbo.FPD_fn_ToDate
     4. dbo.FPD_sp_002_RefreshUserDetails   HR -> cache refresh
     5. dbo.FPD_vw_000_PetrolSource         Petrol Details + parsed dates (auto-built)
     6. dbo.FPD_vw_001_PetrolDashboard      cleaned + categorised + department
     7. dbo.FPD_vw_002_StatementDates       Statement Date dropdown
     8. dbo.FPD_vw_003_Departments          Department dropdown
     9. dbo.FPD_sp_001_DashboardData        lookup procedure for the hidden table
    10. Permissions, first HR load, validation
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

/* =====================================================================================
   0. PRE-CHECK + CLEAN-UP OF v1.0 / v1.1 OBJECTS
   ===================================================================================== */
IF OBJECT_ID(N'dbo.[Petrol Details]') IS NULL
BEGIN
    DECLARE @db sysname = DB_NAME();
    RAISERROR(N'dbo.[Petrol Details] not found in [%s]. Connect SSMS to AZ-SAN-DATA-ECM and run again. Script stopped.', 16, 1, @db);
    SET NOEXEC ON;
END
GO
PRINT N'Connected to database: ' + DB_NAME() + N'  (server: ' + @@SERVERNAME + N')';
IF OBJECT_ID(N'dbo.FPD_syn_UserDetails', N'SN') IS NOT NULL DROP SYNONYM dbo.FPD_syn_UserDetails;
IF OBJECT_ID(N'dbo.FPD_vw_000_UserDetails', N'V') IS NOT NULL DROP VIEW dbo.FPD_vw_000_UserDetails;
GO

/* =====================================================================================
   1. ELASTIC QUERY LINK TO az-san-data-hr
   >>> @HrPassword must match the password in FPD_00_HR_Setup.sql
   >>> @HrServer NULL = same Azure SQL server as this database
   ===================================================================================== */
DECLARE @HrDatabase   sysname       = N'az-san-data-hr';
DECLARE @HrServer     nvarchar(256) = NULL;                          -- e.g. N'myserver.database.windows.net'
DECLARE @HrUser       sysname       = N'FPD_HR_Reader';
DECLARE @HrPassword   nvarchar(128) = N'Kyocera#Petrol2026!Link';
DECLARE @MasterKeyPwd nvarchar(128) = N'Kyocera#Mkey2026!Secure';

IF @HrServer IS NULL
    SET @HrServer = CASE WHEN CHARINDEX(N'.', @@SERVERNAME) > 0 THEN @@SERVERNAME
                         ELSE @@SERVERNAME + N'.database.windows.net' END;

DECLARE @cmd nvarchar(max), @step nvarchar(100);
SET @HrPassword   = REPLACE(@HrPassword,   N'''', N'''''');   -- escape quotes once, up front
SET @MasterKeyPwd = REPLACE(@MasterKeyPwd, N'''', N'''''');

BEGIN TRY
    SET @step = N'master key';
    IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = N'##MS_DatabaseMasterKey##')
    BEGIN
        SET @cmd = N'CREATE MASTER KEY ENCRYPTION BY PASSWORD = N''' + @MasterKeyPwd + N''';';
        EXEC sys.sp_executesql @cmd;
    END

    SET @step = N'drop old link objects';
    IF OBJECT_ID(N'dbo.FPD_ext_HR_UserDetails') IS NOT NULL
        DROP EXTERNAL TABLE dbo.FPD_ext_HR_UserDetails;
    IF EXISTS (SELECT 1 FROM sys.external_data_sources WHERE name = N'FPD_HR_Source')
        DROP EXTERNAL DATA SOURCE FPD_HR_Source;
    IF EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'FPD_HR_Cred')
        DROP DATABASE SCOPED CREDENTIAL FPD_HR_Cred;

    SET @step = N'credential';
    SET @cmd = N'CREATE DATABASE SCOPED CREDENTIAL FPD_HR_Cred WITH IDENTITY = N''' + @HrUser
             + N''', SECRET = N''' + @HrPassword + N''';';
    EXEC sys.sp_executesql @cmd;

    SET @step = N'external data source';
    SET @cmd = N'CREATE EXTERNAL DATA SOURCE FPD_HR_Source WITH (TYPE = RDBMS, LOCATION = N''' + @HrServer
             + N''', DATABASE_NAME = N''' + @HrDatabase + N''', CREDENTIAL = FPD_HR_Cred);';
    EXEC sys.sp_executesql @cmd;

    SET @step = N'external table';
    SET @cmd = N'CREATE EXTERNAL TABLE dbo.FPD_ext_HR_UserDetails
          ( [Name]          nvarchar(200) NULL,
            [Login]         nvarchar(200) NULL,
            [Email]         nvarchar(200) NULL,
            [Department]    nvarchar(200) NULL,
            [ManName]       nvarchar(200) NULL,
            [JobTitle]      nvarchar(200) NULL,
            [StaffNumber]   nvarchar(50)  NULL,
            [Status]        nvarchar(50)  NULL,
            [EffectiveDate] nvarchar(30)  NULL )
          WITH (DATA_SOURCE = FPD_HR_Source, SCHEMA_NAME = N''dbo'', OBJECT_NAME = N''FPD_HR_vw_UserDetails'');';
    EXEC sys.sp_executesql @cmd;

    PRINT N'HR link created -> ' + @HrServer + N' / ' + @HrDatabase;
END TRY
BEGIN CATCH
    PRINT N'WARNING: HR link failed at step [' + @step + N']: ' + ERROR_MESSAGE();
    PRINT N'         The dashboard still builds; departments show "Unassigned" until the link works.';
END CATCH
GO

/* =====================================================================================
   2. LOCAL HR CACHE  (replaces the v1.1 fallback table)
   ===================================================================================== */
IF OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U') IS NOT NULL
   AND COL_LENGTH(N'dbo.FPD_002_UserDetails', N'LoadedAt') IS NULL
    DROP TABLE dbo.FPD_002_UserDetails;
GO
IF OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U') IS NULL
    CREATE TABLE dbo.FPD_002_UserDetails
    (
        UserRowID     int IDENTITY(1,1) NOT NULL CONSTRAINT PK_FPD_002_UserDetails PRIMARY KEY,
        [Name]        nvarchar(200) NULL,
        [Login]       nvarchar(200) NULL,
        [Email]       nvarchar(200) NULL,
        [Department]  nvarchar(200) NULL,
        [ManName]     nvarchar(200) NULL,
        [JobTitle]    nvarchar(200) NULL,
        [StaffNumber] nvarchar(50)  NULL,
        [Status]      nvarchar(50)  NULL,
        [EffectiveDate] date        NULL,
        [IsActive]    bit           NOT NULL CONSTRAINT DF_FPD_002_IsActive DEFAULT (1),
        [Surname]     nvarchar(100) NULL,
        [Initial]     nchar(1)      NULL,
        [LoadedAt]    datetime2(0)  NOT NULL CONSTRAINT DF_FPD_002_LoadedAt DEFAULT (SYSUTCDATETIME())
    );
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_FPD_002_Name' AND object_id = OBJECT_ID(N'dbo.FPD_002_UserDetails'))
    CREATE INDEX IX_FPD_002_Name ON dbo.FPD_002_UserDetails ([Name]) INCLUDE ([Department], [IsActive], [EffectiveDate]);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_FPD_002_Surname' AND object_id = OBJECT_ID(N'dbo.FPD_002_UserDetails'))
    CREATE INDEX IX_FPD_002_Surname ON dbo.FPD_002_UserDetails ([Surname], [Initial]);
GO

/* =====================================================================================
   3. HELPERS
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

/* Text -> date. Handles yyyy-mm-dd[ time], dd/mm/yyyy, dd-mm-yyyy, dd.mm.yyyy, yyyy/mm/dd,
   31 Oct 2026, Oct 31, 2026, yyyymmdd, "October 2026" (-> month end), Excel serial 46326 */
CREATE OR ALTER FUNCTION dbo.FPD_fn_ToDate (@s nvarchar(50))
RETURNS TABLE
AS
RETURN
    SELECT d = CASE
                 WHEN c.s = N'' THEN NULL
                 WHEN c.s NOT LIKE N'%[^0-9.]%' AND TRY_CONVERT(float, c.s) BETWEEN 20000 AND 80000
                      THEN DATEADD(DAY, CONVERT(int, FLOOR(TRY_CONVERT(float, c.s))) - 2, CONVERT(date, '19000101'))
                 ELSE COALESCE(TRY_CONVERT(date, c.s, 121), TRY_CONVERT(date, c.s, 126),
                               TRY_CONVERT(date, c.s, 103), TRY_CONVERT(date, c.s, 105),
                               TRY_CONVERT(date, c.s, 104), TRY_CONVERT(date, c.s, 111),
                               TRY_CONVERT(date, c.s, 106), TRY_CONVERT(date, c.s, 107),
                               TRY_CONVERT(date, c.s, 112),
                               TRY_CONVERT(date, LEFT(c.s, 10), 103), TRY_CONVERT(date, LEFT(c.s, 10), 121),
                               TRY_CONVERT(date, c.s),
                               EOMONTH(TRY_CONVERT(date, N'01 ' + c.s, 106)))
               END
    FROM (SELECT s = LTRIM(RTRIM(REPLACE(ISNULL(@s, N''), NCHAR(160), N' ')))) AS c;
GO

/* =====================================================================================
   4. HR -> CACHE REFRESH  (keeps the last good cache if the HR link fails)
   ===================================================================================== */
CREATE OR ALTER PROCEDURE dbo.FPD_sp_002_RefreshUserDetails
    @Raise bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    BEGIN TRY
        IF OBJECT_ID(N'dbo.FPD_ext_HR_UserDetails') IS NULL
            THROW 50001, N'dbo.FPD_ext_HR_UserDetails is missing - re-run section 1 of FPD_01.', 1;

        CREATE TABLE #raw ([Name] nvarchar(200), [Login] nvarchar(200), [Email] nvarchar(200),
                           [Department] nvarchar(200), [ManName] nvarchar(200), [JobTitle] nvarchar(200),
                           [StaffNumber] nvarchar(50), [Status] nvarchar(50), [EffectiveDate] nvarchar(30));

        INSERT #raw SELECT [Name], [Login], [Email], [Department], [ManName], [JobTitle],
                           [StaffNumber], [Status], [EffectiveDate]
                    FROM dbo.FPD_ext_HR_UserDetails;

        IF NOT EXISTS (SELECT 1 FROM #raw)
            THROW 50002, N'HR view returned 0 rows - cache not replaced.', 1;

        BEGIN TRAN;
            DELETE dbo.FPD_002_UserDetails;
            INSERT dbo.FPD_002_UserDetails
                  ([Name], [Login], [Email], [Department], [ManName], [JobTitle], [StaffNumber],
                   [Status], [EffectiveDate], [IsActive], [Surname], [Initial], [LoadedAt])
            SELECT n.NameClean, r.[Login], r.[Email], r.[Department], r.[ManName], r.[JobTitle], r.[StaffNumber],
                   r.[Status],
                   (SELECT f.d FROM dbo.FPD_fn_ToDate(r.[EffectiveDate]) AS f),
                   CASE WHEN r.[Status] IS NULL
                          OR UPPER(r.[Status]) IN (N'ACTIVE', N'A', N'1', N'Y', N'YES', N'EMPLOYED', N'CURRENT', N'PERMANENT')
                        THEN 1 ELSE 0 END,
                   NULLIF(REVERSE(LEFT(REVERSE(n.NameClean), CHARINDEX(N' ', REVERSE(n.NameClean) + N' ') - 1)), N''),
                   NULLIF(LEFT(n.NameClean, 1), N''),
                   SYSUTCDATETIME()
            FROM #raw AS r
            CROSS APPLY (SELECT NameClean = NULLIF(LTRIM(RTRIM(REPLACE(REPLACE(ISNULL(r.[Name], N''), N'  ', N' '), N'  ', N' '))), N'')) AS n;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        IF @Raise = 1 THROW;
    END CATCH
END
GO

/* =====================================================================================
   5. dbo.FPD_vw_000_PetrolSource - Petrol Details + parsed dates (built for the real
      column data types, so date / text / number columns all work)
   ===================================================================================== */
DECLARE @pid int = OBJECT_ID(N'dbo.[Petrol Details]');
DECLARE @tg TABLE (Ord int, Alias sysname, Pri int, Candidate sysname);
INSERT @tg VALUES
 (1, N'SD', 1, N'Statement Date'), (1, N'SD', 2, N'StatementDate'), (1, N'SD', 3, N'Statement_Date'),
 (2, N'T1', 1, N'Date of Transaction'), (2, N'T1', 2, N'Transaction Date'), (2, N'T1', 3, N'TransactionDate'), (2, N'T1', 4, N'Txn Date'),
 (3, N'T2', 1, N'Date');

DECLARE @o int = 1, @col sysname, @typ sysname, @q nvarchar(300), @e nvarchar(max),
        @eSD nvarchar(max), @eT1 nvarchar(max), @eT2 nvarchar(max), @sql nvarchar(max);
WHILE @o <= 3
BEGIN
    SELECT @col = NULL, @typ = NULL;
    SELECT TOP (1) @col = c.name, @typ = TYPE_NAME(c.system_type_id)
    FROM @tg AS t JOIN sys.columns AS c ON c.object_id = @pid AND c.name = t.Candidate
    WHERE t.Ord = @o ORDER BY t.Pri;

    SET @q = N'p.' + QUOTENAME(@col);
    SET @e = CASE
        WHEN @col IS NULL THEN N'CAST(NULL AS date)'
        WHEN @typ IN (N'date', N'datetime', N'datetime2', N'smalldatetime', N'datetimeoffset')
             THEN N'CONVERT(date, ' + @q + N')'
        WHEN @typ IN (N'tinyint', N'smallint', N'int', N'bigint', N'decimal', N'numeric', N'float', N'real', N'money', N'smallmoney')
             THEN N'CASE WHEN CONVERT(float, ' + @q + N') BETWEEN 20000 AND 80000 '
                + N'THEN DATEADD(DAY, CONVERT(int, FLOOR(CONVERT(float, ' + @q + N'))) - 2, CONVERT(date, ''19000101'')) '
                + N'WHEN CONVERT(float, ' + @q + N') BETWEEN 19000101 AND 29991231 '
                + N'THEN TRY_CONVERT(date, CONVERT(varchar(8), CONVERT(int, CONVERT(float, ' + @q + N'))), 112) END'
        ELSE N'(SELECT f.d FROM dbo.FPD_fn_ToDate(CONVERT(nvarchar(50), ' + @q + N')) AS f)'
    END;
    PRINT N'  Date column ' + CAST(@o AS nvarchar(2)) + N': ' + ISNULL(@col + N' (' + @typ + N')', N'(not found)');

    IF @o = 1 SET @eSD = @e;
    IF @o = 2 SET @eT1 = @e;
    IF @o = 3 SET @eT2 = @e;
    SET @o += 1;
END

IF @eSD = N'CAST(NULL AS date)'
    RAISERROR(N'WARNING: no Statement Date column found in dbo.[Petrol Details] - the dropdown will be empty.', 10, 1);

SET @sql = N'CREATE OR ALTER VIEW dbo.FPD_vw_000_PetrolSource
AS
/* Auto-built by FPD_01 v1.2 */
SELECT p.*,
       FPD_StatementDate = ' + @eSD + N',
       FPD_TxnDate       = COALESCE(' + @eT1 + N', ' + @eT2 + N')
FROM dbo.[Petrol Details] AS p;';
EXEC sys.sp_executesql @sql;
PRINT N'dbo.FPD_vw_000_PetrolSource created.';
GO

/* =====================================================================================
   6. MAIN VIEW - dbo.FPD_vw_001_PetrolDashboard
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_001_PetrolDashboard
AS
SELECT
    StatementDate    = p.FPD_StatementDate,
    StatementDateKey = CAST(CONVERT(char(10), p.FPD_StatementDate, 23) AS nvarchar(10)),
    StatementYear    = YEAR(p.FPD_StatementDate),
    StatementMonth   = DATENAME(MONTH, p.FPD_StatementDate),
    EmpName          = nm.NameClean,
    Department       = COALESCE(u.[Department], N'Unassigned'),
    ManagerName      = ISNULL(u.[ManName], N''),
    JobTitle         = ISNULL(u.[JobTitle], N''),
    StaffNumber      = ISNULL(u.[StaffNumber], N''),
    EmpLogin         = ISNULL(u.[Login], N''),
    DeptMatched      = CASE WHEN u.UserRowID IS NULL THEN N'N' ELSE N'Y' END,
    MatchType        = CASE WHEN u.UserRowID IS NULL THEN N'None' WHEN u.Exact = 1 THEN N'Exact' ELSE N'Initial+Surname' END,
    TxnDate          = p.FPD_TxnDate,
    TxnDateKey       = ISNULL(CONVERT(char(10), p.FPD_TxnDate, 23), ''),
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
FROM dbo.FPD_vw_000_PetrolSource AS p
CROSS APPLY (SELECT NameClean = LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(200), ISNULL(p.[Name], N'')),
                                 N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS nm
CROSS APPLY (SELECT NSurname = NULLIF(REVERSE(LEFT(REVERSE(nm.NameClean), CHARINDEX(N' ', REVERSE(nm.NameClean) + N' ') - 1)), N''),
                    NInitial = NULLIF(LEFT(nm.NameClean, 1), N'')) AS ns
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
OUTER APPLY (SELECT TOP (1) ud.UserRowID, ud.[Login], ud.[Department], ud.[ManName], ud.[JobTitle], ud.[StaffNumber],
                    Exact = CASE WHEN ud.[Name] = nm.NameClean OR ud.[Login] = nm.NameClean OR ud.[Email] = nm.NameClean THEN 1 ELSE 0 END
             FROM dbo.FPD_002_UserDetails AS ud
             WHERE nm.NameClean <> N''
               AND (   ud.[Name]  = nm.NameClean
                    OR ud.[Login] = nm.NameClean
                    OR ud.[Email] = nm.NameClean
                    OR (ud.[Surname] = ns.NSurname AND ud.[Initial] = ns.NInitial))
             ORDER BY CASE WHEN ud.[Name] = nm.NameClean OR ud.[Login] = nm.NameClean OR ud.[Email] = nm.NameClean THEN 0 ELSE 1 END,
                      ud.[IsActive] DESC,
                      ud.[EffectiveDate] DESC) AS u;
GO

/* =====================================================================================
   7. STATEMENT DATE DROPDOWN - reads Petrol Details directly (no HR dependency)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_002_StatementDates
AS
SELECT DISTINCT
    StatementDateKey   = CAST(CONVERT(char(10), s.FPD_StatementDate, 23) AS nvarchar(10)),   -- 2026-10-31
    StatementDateLabel = CAST(CONVERT(nvarchar(20), s.FPD_StatementDate, 106) AS nvarchar(20)), -- 31 Oct 2026
    SortKey            = 99999999 - CONVERT(int, CONVERT(char(8), s.FPD_StatementDate, 112))
FROM dbo.FPD_vw_000_PetrolSource AS s
WHERE s.FPD_StatementDate IS NOT NULL;
GO

/* =====================================================================================
   8. DEPARTMENT DROPDOWN - from the HR cache
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_003_Departments
AS
SELECT Department = CAST(N'All' AS nvarchar(200)), SortKey = 0
UNION
SELECT DISTINCT ud.[Department], 1
FROM dbo.FPD_002_UserDetails AS ud
WHERE ud.[Department] IS NOT NULL
UNION
SELECT N'Unassigned', 2;
GO

/* =====================================================================================
   9. LOOKUP STORED PROCEDURE - dbo.FPD_sp_001_DashboardData (same output shape as v1.0)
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

    -- Refresh HR departments when the cache is older than 12 hours (silent on failure)
    IF @ok = 1 AND NOT EXISTS (SELECT 1 FROM dbo.FPD_002_UserDetails
                               WHERE LoadedAt > DATEADD(HOUR, -12, SYSUTCDATETIME()))
        EXEC dbo.FPD_sp_002_RefreshUserDetails @Raise = 0;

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
   10. PERMISSIONS - replace [LF_FORMS_SQL_LOGIN] with the Forms data source user
   ===================================================================================== */
-- GRANT SELECT  ON dbo.FPD_vw_002_StatementDates TO [LF_FORMS_SQL_LOGIN];
-- GRANT SELECT  ON dbo.FPD_vw_003_Departments    TO [LF_FORMS_SQL_LOGIN];
-- GRANT EXECUTE ON dbo.FPD_sp_001_DashboardData  TO [LF_FORMS_SQL_LOGIN];
GO

/* =====================================================================================
   11. FIRST HR LOAD - shows the real error if the HR link is not working
   ===================================================================================== */
EXEC dbo.FPD_sp_002_RefreshUserDetails @Raise = 1;
GO

/* =====================================================================================
   12. VALIDATION
   ===================================================================================== */
-- 12.1 HR cache
SELECT HRUsers = COUNT(*), WithDepartment = SUM(CASE WHEN [Department] IS NOT NULL THEN 1 ELSE 0 END),
       LastLoadedUTC = MAX(LoadedAt)
FROM dbo.FPD_002_UserDetails;

-- 12.2 Statement Date dropdown - exactly what Laserfiche will list
SELECT StatementDateKey, StatementDateLabel FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey;

-- 12.3 Statement Date values that could NOT be read (should return no rows)
SELECT TOP (50) RawStatementDate = CONVERT(nvarchar(100), s.[Statement Date]), Lines = COUNT(*)
FROM dbo.FPD_vw_000_PetrolSource AS s
WHERE s.FPD_StatementDate IS NULL
GROUP BY CONVERT(nvarchar(100), s.[Statement Date])
ORDER BY Lines DESC;

-- 12.4 Row counts: source vs view (must be equal)
SELECT SourceRows = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       ViewRows   = (SELECT COUNT(*) FROM dbo.FPD_vw_001_PetrolDashboard);

-- 12.5 Department match quality
SELECT MatchType, Names = COUNT(DISTINCT EmpName), Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard GROUP BY MatchType;

-- 12.6 Card names with no HR match (fix the name in HR or on the statement)
SELECT EmpName, Lines = COUNT(*)
FROM dbo.FPD_vw_001_PetrolDashboard WHERE DeptMatched = N'N'
GROUP BY EmpName ORDER BY Lines DESC;

-- 12.7 Department dropdown
SELECT Department FROM dbo.FPD_vw_003_Departments ORDER BY SortKey, Department;

-- 12.8 Stored procedure tests
DECLARE @lastDate nvarchar(30) = (SELECT TOP (1) StatementDateKey FROM dbo.FPD_vw_002_StatementDates ORDER BY SortKey);
DECLARE @tok nvarchar(300) = ISNULL(@lastDate, N'') + N'|All|123';
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = @tok;      -- returns rows
EXEC dbo.FPD_sp_001_DashboardData @StatementDate = @lastDate, @Department = N'All', @RunToken = N'stale';  -- returns 0 rows
GO

SET NOEXEC OFF;
GO
