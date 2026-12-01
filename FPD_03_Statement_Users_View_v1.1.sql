/* =====================================================================================
   FPD_03  v1.1  |  RUN ON: az-san-data-ecm   (after FPD_00b on az-san-data-hr)
   dbo.FPD_vw_005_StatementUsers = dbo.Petrol_Statements + ALL user details LIVE from
   az-san-data-hr.dbo.FPD_HR_vw_UserDetails (Elastic Query external table dbo.FPD_ext_HR_Users)
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

/* =====================================================================================
   1. HR LINK  - creates master key / credential / data source only if missing,
      then (re)creates external table dbo.FPD_ext_HR_Users with ALL columns.
      Passwords must match FPD_00_HR_Setup.sql.
   ===================================================================================== */
DECLARE @HrDatabase   sysname       = N'az-san-data-hr';
DECLARE @HrServer     nvarchar(256) = NULL;                       -- NULL = same server
DECLARE @HrUser       sysname       = N'FPD_HR_Reader';
DECLARE @HrPassword   nvarchar(128) = N'Kyocera#Petrol2026!Link';
DECLARE @MasterKeyPwd nvarchar(128) = N'Kyocera#Mkey2026!Secure';
DECLARE @cmd nvarchar(max), @step nvarchar(100);

IF @HrServer IS NULL
    SET @HrServer = CASE WHEN CHARINDEX(N'.', @@SERVERNAME) > 0 THEN @@SERVERNAME
                         ELSE @@SERVERNAME + N'.database.windows.net' END;

BEGIN TRY
    SET @step = N'master key';
    IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = N'##MS_DatabaseMasterKey##')
    BEGIN
        SET @cmd = N'CREATE MASTER KEY ENCRYPTION BY PASSWORD = N''' + REPLACE(@MasterKeyPwd, N'''', N'''''') + N''';';
        EXEC sys.sp_executesql @cmd;
    END

    SET @step = N'credential';
    IF NOT EXISTS (SELECT 1 FROM sys.database_scoped_credentials WHERE name = N'FPD_HR_Cred')
    BEGIN
        SET @cmd = N'CREATE DATABASE SCOPED CREDENTIAL FPD_HR_Cred WITH IDENTITY = N''' + @HrUser
                 + N''', SECRET = N''' + REPLACE(@HrPassword, N'''', N'''''') + N''';';
        EXEC sys.sp_executesql @cmd;
    END

    SET @step = N'external data source';
    IF NOT EXISTS (SELECT 1 FROM sys.external_data_sources WHERE name = N'FPD_HR_Source')
    BEGIN
        SET @cmd = N'CREATE EXTERNAL DATA SOURCE FPD_HR_Source WITH (TYPE = RDBMS, LOCATION = N''' + @HrServer
                 + N''', DATABASE_NAME = N''' + @HrDatabase + N''', CREDENTIAL = FPD_HR_Cred);';
        EXEC sys.sp_executesql @cmd;
    END

    SET @step = N'external table';
    IF OBJECT_ID(N'dbo.FPD_vw_005_StatementUsers', N'V') IS NOT NULL DROP VIEW dbo.FPD_vw_005_StatementUsers;
    IF OBJECT_ID(N'dbo.FPD_vw_000_Users', N'V')          IS NOT NULL DROP VIEW dbo.FPD_vw_000_Users;
    IF OBJECT_ID(N'dbo.FPD_ext_HR_Users')                IS NOT NULL DROP EXTERNAL TABLE dbo.FPD_ext_HR_Users;
    SET @cmd = N'CREATE EXTERNAL TABLE dbo.FPD_ext_HR_Users
      ( [Name] nvarchar(200) NULL, [Login] nvarchar(200) NULL, [Email] nvarchar(200) NULL,
        [Department] nvarchar(200) NULL, [ManName] nvarchar(200) NULL, [JobTitle] nvarchar(200) NULL,
        [StaffNumber] nvarchar(50) NULL, [Status] nvarchar(50) NULL, [EffectiveDate] nvarchar(30) NULL,
        [Manager] nvarchar(200) NULL, [SAPNumber] nvarchar(50) NULL )
      WITH (DATA_SOURCE = FPD_HR_Source, SCHEMA_NAME = N''dbo'', OBJECT_NAME = N''FPD_HR_vw_UserDetails'');';
    EXEC sys.sp_executesql @cmd;

    SET @step = N'test read';
    DECLARE @n int;
    SET @cmd = N'SELECT @n = COUNT(*) FROM dbo.FPD_ext_HR_Users;';
    EXEC sys.sp_executesql @cmd, N'@n int OUTPUT', @n = @n OUTPUT;
    PRINT N'HR link OK -> ' + @HrServer + N' / ' + @HrDatabase + N' : ' + CAST(@n AS nvarchar(10)) + N' users';
END TRY
BEGIN CATCH
    DECLARE @m nvarchar(2000) = N'HR link failed at step [' + @step + N']: ' + ERROR_MESSAGE();
    RAISERROR(@m, 16, 1);
    SET NOEXEC ON;
END CATCH
GO

/* =====================================================================================
   2. dbo.FPD_vw_000_Users - all columns from FPD_HR_vw_UserDetails, typed
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_000_Users
AS
SELECT [Name]          = LTRIM(RTRIM(REPLACE(REPLACE(h.[Name], N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT,
       [Login]         = h.[Login]       COLLATE DATABASE_DEFAULT,
       [Email]         = h.[Email]       COLLATE DATABASE_DEFAULT,
       [Department]    = h.[Department]  COLLATE DATABASE_DEFAULT,
       [Manager]       = h.[Manager]     COLLATE DATABASE_DEFAULT,
       [ManName]       = h.[ManName]     COLLATE DATABASE_DEFAULT,
       [JobTitle]      = h.[JobTitle]    COLLATE DATABASE_DEFAULT,
       [StaffNumber]   = h.[StaffNumber] COLLATE DATABASE_DEFAULT,
       [SAPNumber]     = h.[SAPNumber]   COLLATE DATABASE_DEFAULT,
       [Status]        = h.[Status]      COLLATE DATABASE_DEFAULT,
       [EffectiveDate] = COALESCE(TRY_CONVERT(date, h.[EffectiveDate], 121), TRY_CONVERT(date, h.[EffectiveDate], 103),
                                  TRY_CONVERT(date, h.[EffectiveDate])),
       [UserSource]    = CAST(N'az-san-data-hr.FPD_HR_vw_UserDetails' AS nvarchar(60))
FROM dbo.FPD_ext_HR_Users AS h;
GO

/* =====================================================================================
   3. dbo.FPD_vw_005_StatementUsers
      Users are ranked ONCE (best row per name) to keep the remote query light.
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_005_StatementUsers
AS
WITH U AS
(
    SELECT us.*,
           USurname = NULLIF(REVERSE(LEFT(REVERSE(ISNULL(us.[Name], N'')), CHARINDEX(N' ', REVERSE(ISNULL(us.[Name], N'')) + N' ') - 1)), N''),
           UInitial = NULLIF(LEFT(ISNULL(us.[Name], N''), 1), N''),
           ActiveRank = CASE WHEN UPPER(ISNULL(us.[Status], N'ACTIVE')) IN (N'ACTIVE', N'A', N'1', N'Y', N'YES', N'EMPLOYED', N'CURRENT', N'PERMANENT') THEN 0 ELSE 1 END
    FROM dbo.FPD_vw_000_Users AS us
)
SELECT
    StatementId      = s.StatementId,
    StatementDate    = sd.d,
    StatementDateKey = CAST(CONVERT(char(10), sd.d, 23) AS nvarchar(10)),
    StatementYear    = YEAR(sd.d),
    StatementMonthNo = MONTH(sd.d),
    StatementMonth   = DATENAME(MONTH, sd.d),
    StatementDateRaw = s.StatementDate,
    AccountHolder    = h.HolderClean,
    AccountNumber    = LTRIM(RTRIM(s.AccountNumber)),
    StatementValue   = CAST(ISNULL(s.StatementValue, 0) AS decimal(18,2)),
    SQLValue         = CAST(ISNULL(s.SQLValue, 0)       AS decimal(18,2)),
    BankCharges      = CAST(ISNULL(s.BankCharges, 0)    AS decimal(18,2)),
    ValueDifference  = CAST(ISNULL(s.StatementValue, 0) - ISNULL(s.SQLValue, 0) AS decimal(18,2)),
    Balanced         = CASE WHEN ABS(ISNULL(s.StatementValue, 0) - ISNULL(s.SQLValue, 0)) < 0.05 THEN N'Yes' ELSE N'No' END,
    EmpName          = COALESCE(u.[Name], h.HolderClean),
    EmpLogin         = ISNULL(u.[Login], N''),
    EmpEmail         = ISNULL(u.[Email], N''),
    Department       = COALESCE(u.[Department], N'Unassigned'),
    Manager          = ISNULL(u.[Manager], N''),
    ManagerName      = ISNULL(u.[ManName], N''),
    JobTitle         = ISNULL(u.[JobTitle], N''),
    StaffNumber      = ISNULL(u.[StaffNumber], N''),
    SAPNumber        = ISNULL(u.[SAPNumber], N''),
    EmpStatus        = ISNULL(u.[Status], N''),
    EffectiveDate    = u.[EffectiveDate],
    MatchType        = ISNULL(u.MatchType, N'None'),
    UserSource       = ISNULL(u.[UserSource], N'')
FROM dbo.Petrol_Statements AS s
CROSS APPLY (SELECT HolderClean = LTRIM(RTRIM(REPLACE(REPLACE(ISNULL(s.AccountHolder, N''), N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS h
CROSS APPLY (SELECT HSurname = NULLIF(REVERSE(LEFT(REVERSE(h.HolderClean), CHARINDEX(N' ', REVERSE(h.HolderClean) + N' ') - 1)), N''),
                    HInitial = NULLIF(LEFT(h.HolderClean, 1), N'')) AS hn
CROSS APPLY (SELECT x = LTRIM(RTRIM(CONVERT(nvarchar(50), s.StatementDate)))) AS r
CROSS APPLY (SELECT d = COALESCE(TRY_CONVERT(date, r.x, 121), TRY_CONVERT(date, r.x, 103), TRY_CONVERT(date, r.x, 105),
                                 TRY_CONVERT(date, r.x, 111), TRY_CONVERT(date, r.x, 106), TRY_CONVERT(date, r.x, 107),
                                 TRY_CONVERT(date, r.x, 112), TRY_CONVERT(date, LEFT(r.x, 10), 103), TRY_CONVERT(date, r.x),
                                 EOMONTH(TRY_CONVERT(date, N'01 ' + r.x, 106)))) AS sd
OUTER APPLY (SELECT TOP (1) U.*,
                    MatchType = CASE WHEN U.[Name] = h.HolderClean THEN N'Exact name'
                                     WHEN U.[Login] = h.HolderClean OR U.[Email] = h.HolderClean THEN N'Login/Email'
                                     ELSE N'Initial+Surname' END
             FROM U
             WHERE h.HolderClean <> N''
               AND (   U.[Name]  = h.HolderClean
                    OR U.[Login] = h.HolderClean
                    OR U.[Email] = h.HolderClean
                    OR (U.USurname = hn.HSurname AND U.UInitial = hn.HInitial))
             ORDER BY CASE WHEN U.[Name] = h.HolderClean THEN 0
                           WHEN U.[Login] = h.HolderClean OR U.[Email] = h.HolderClean THEN 1 ELSE 2 END,
                      U.ActiveRank,
                      U.[EffectiveDate] DESC) AS u;
GO

/* =====================================================================================
   4. VALIDATION
   ===================================================================================== */
SELECT HRUsers = COUNT(*), WithManager = COUNT([Manager]), WithSAP = COUNT([SAPNumber]) FROM dbo.FPD_vw_000_Users;

SELECT StatementRows = (SELECT COUNT(*) FROM dbo.Petrol_Statements),
       ViewRows      = (SELECT COUNT(*) FROM dbo.FPD_vw_005_StatementUsers);

SELECT MatchType, Holders = COUNT(DISTINCT AccountHolder), Statements = COUNT(*)
FROM dbo.FPD_vw_005_StatementUsers GROUP BY MatchType;

SELECT AccountHolder, AccountNumber, Statements = COUNT(*)
FROM dbo.FPD_vw_005_StatementUsers WHERE MatchType = N'None'
GROUP BY AccountHolder, AccountNumber ORDER BY Statements DESC;

SELECT TOP (50) * FROM dbo.FPD_vw_005_StatementUsers ORDER BY StatementDate DESC, AccountHolder;
GO
SET NOEXEC OFF;
GO
