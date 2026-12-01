/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  FPD_03  v1.0
   View: dbo.FPD_vw_005_StatementUsers
         dbo.Petrol_Statements  +  User_Details (Department, Manager, Job Title, Staff/SAP no.)
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm  (the database that holds dbo.Petrol_Statements)
   USER SOURCE (picked automatically):
     1. dbo.User_Details in THIS database        -> all columns incl. Manager + SAP NUMBER
     2. dbo.FPD_002_UserDetails (HR cache)       -> loaded from az-san-data-hr by FPD_01
                                                    (Manager + SAP NUMBER = NULL)
   MATCH  : AccountHolder -> Name (exact) -> Login / Email -> Initial + Surname
            Active employees and latest Effective Date win.
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

/* 0. PRE-CHECK --------------------------------------------------------------------- */
IF OBJECT_ID(N'dbo.Petrol_Statements') IS NULL
BEGIN
    DECLARE @db sysname = DB_NAME();
    RAISERROR(N'dbo.Petrol_Statements not found in [%s]. Connect to az-san-data-ecm. Script stopped.', 16, 1, @db);
    SET NOEXEC ON;
END
GO

/* =====================================================================================
   1. dbo.FPD_vw_000_Users - one normalised user list, whichever source exists
   ===================================================================================== */
DECLARE @sql nvarchar(max);

IF OBJECT_ID(N'dbo.User_Details') IS NOT NULL
BEGIN
    SET @sql = N'
CREATE OR ALTER VIEW dbo.FPD_vw_000_Users
AS
SELECT [Name]          = NULLIF(LTRIM(RTRIM(REPLACE(CONVERT(nvarchar(200), u.[Name]), N''  '', N'' ''))), N'''') COLLATE DATABASE_DEFAULT,
       [Login]         = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Login]))), N'''')        COLLATE DATABASE_DEFAULT,
       [Email]         = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Email]))), N'''')        COLLATE DATABASE_DEFAULT,
       [Department]    = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Department]))), N'''')   COLLATE DATABASE_DEFAULT,
       [Manager]       = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Manager]))), N'''')      COLLATE DATABASE_DEFAULT,
       [ManName]       = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Man Name]))), N'''')     COLLATE DATABASE_DEFAULT,
       [JobTitle]      = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Job_Title]))), N'''')    COLLATE DATABASE_DEFAULT,
       [StaffNumber]   = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[Staff Number]))), N'''') COLLATE DATABASE_DEFAULT,
       [SAPNumber]     = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[SAP NUMBER]))), N'''')   COLLATE DATABASE_DEFAULT,
       [Status]        = NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[Status]))), N'''')       COLLATE DATABASE_DEFAULT,
       [EffectiveDate] = COALESCE(TRY_CONVERT(date, CONVERT(nvarchar(30), u.[Effective Date], 121), 121),
                                  TRY_CONVERT(date, CONVERT(nvarchar(30), u.[Effective Date]), 103),
                                  TRY_CONVERT(date, u.[Effective Date])),
       [UserSource]    = CAST(N''dbo.User_Details'' AS nvarchar(50))
FROM dbo.User_Details AS u;';
    PRINT N'User source: dbo.User_Details (local)';
END
ELSE IF OBJECT_ID(N'dbo.FPD_002_UserDetails', N'U') IS NOT NULL
BEGIN
    SET @sql = N'
CREATE OR ALTER VIEW dbo.FPD_vw_000_Users
AS
SELECT [Name], [Login], [Email], [Department],
       [Manager]       = CAST(NULL AS nvarchar(200)),
       [ManName], [JobTitle], [StaffNumber],
       [SAPNumber]     = CAST(NULL AS nvarchar(50)),
       [Status], [EffectiveDate],
       [UserSource]    = CAST(N''HR cache (az-san-data-hr)'' AS nvarchar(50))
FROM dbo.FPD_002_UserDetails;';
    PRINT N'User source: dbo.FPD_002_UserDetails (HR cache from az-san-data-hr)';
    IF NOT EXISTS (SELECT 1 FROM dbo.FPD_002_UserDetails)
        PRINT N'WARNING: HR cache is empty - run EXEC dbo.FPD_sp_002_RefreshUserDetails @Raise = 1; (needs the HR link from FPD_01).';
END
ELSE
BEGIN
    RAISERROR(N'No user source found (dbo.User_Details or dbo.FPD_002_UserDetails). Run FPD_01 first. Script stopped.', 16, 1);
    SET NOEXEC ON;
END

IF @sql IS NOT NULL EXEC sys.sp_executesql @sql;
GO

/* =====================================================================================
   2. dbo.FPD_vw_005_StatementUsers - statements + employee details
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FPD_vw_005_StatementUsers
AS
SELECT
    StatementId       = s.StatementId,
    StatementDate     = sd.d,
    StatementDateKey  = CAST(CONVERT(char(10), sd.d, 23) AS nvarchar(10)),
    StatementYear     = YEAR(sd.d),
    StatementMonthNo  = MONTH(sd.d),
    StatementMonth    = DATENAME(MONTH, sd.d),
    StatementDateRaw  = s.StatementDate,
    AccountHolder     = h.HolderClean,
    AccountNumber     = LTRIM(RTRIM(s.AccountNumber)),
    StatementValue    = CAST(ISNULL(s.StatementValue, 0) AS decimal(18,2)),
    SQLValue          = CAST(ISNULL(s.SQLValue, 0)       AS decimal(18,2)),
    BankCharges       = CAST(ISNULL(s.BankCharges, 0)    AS decimal(18,2)),
    ValueDifference   = CAST(ISNULL(s.StatementValue, 0) - ISNULL(s.SQLValue, 0) AS decimal(18,2)),
    Balanced          = CASE WHEN ABS(ISNULL(s.StatementValue, 0) - ISNULL(s.SQLValue, 0)) < 0.05 THEN N'Yes' ELSE N'No' END,
    EmpName           = COALESCE(u.[Name], h.HolderClean),
    EmpLogin          = ISNULL(u.[Login], N''),
    EmpEmail          = ISNULL(u.[Email], N''),
    Department        = COALESCE(u.[Department], N'Unassigned'),
    Manager           = ISNULL(u.[Manager], N''),
    ManagerName       = ISNULL(u.[ManName], N''),
    JobTitle          = ISNULL(u.[JobTitle], N''),
    StaffNumber       = ISNULL(u.[StaffNumber], N''),
    SAPNumber         = ISNULL(u.[SAPNumber], N''),
    EmpStatus         = ISNULL(u.[Status], N''),
    MatchType         = ISNULL(u.MatchType, N'None'),
    UserSource        = ISNULL(u.[UserSource], N'')
FROM dbo.Petrol_Statements AS s
CROSS APPLY (SELECT HolderClean = LTRIM(RTRIM(REPLACE(REPLACE(ISNULL(s.AccountHolder, N''), N'  ', N' '), N'  ', N' '))) COLLATE DATABASE_DEFAULT) AS h
CROSS APPLY (SELECT HSurname = NULLIF(REVERSE(LEFT(REVERSE(h.HolderClean), CHARINDEX(N' ', REVERSE(h.HolderClean) + N' ') - 1)), N''),
                    HInitial = NULLIF(LEFT(h.HolderClean, 1), N'')) AS hn
CROSS APPLY (SELECT x = LTRIM(RTRIM(CONVERT(nvarchar(50), s.StatementDate)))) AS r
CROSS APPLY (SELECT d = COALESCE(TRY_CONVERT(date, r.x, 121), TRY_CONVERT(date, r.x, 103),
                                 TRY_CONVERT(date, r.x, 105), TRY_CONVERT(date, r.x, 111),
                                 TRY_CONVERT(date, r.x, 106), TRY_CONVERT(date, r.x, 107),
                                 TRY_CONVERT(date, r.x, 112), TRY_CONVERT(date, LEFT(r.x, 10), 103),
                                 TRY_CONVERT(date, r.x),
                                 EOMONTH(TRY_CONVERT(date, N'01 ' + r.x, 106)))) AS sd
OUTER APPLY (SELECT TOP (1) us.*,
                    MatchType = CASE WHEN us.[Name] = h.HolderClean THEN N'Exact name'
                                     WHEN us.[Login] = h.HolderClean OR us.[Email] = h.HolderClean THEN N'Login/Email'
                                     ELSE N'Initial+Surname' END
             FROM dbo.FPD_vw_000_Users AS us
             CROSS APPLY (SELECT USurname = NULLIF(REVERSE(LEFT(REVERSE(us.[Name]), CHARINDEX(N' ', REVERSE(us.[Name]) + N' ') - 1)), N''),
                                 UInitial = NULLIF(LEFT(us.[Name], 1), N'')) AS un
             WHERE h.HolderClean <> N''
               AND (   us.[Name]  = h.HolderClean
                    OR us.[Login] = h.HolderClean
                    OR us.[Email] = h.HolderClean
                    OR (un.USurname = hn.HSurname AND un.UInitial = hn.HInitial))
             ORDER BY CASE WHEN us.[Name] = h.HolderClean THEN 0
                           WHEN us.[Login] = h.HolderClean OR us.[Email] = h.HolderClean THEN 1
                           ELSE 2 END,
                      CASE WHEN UPPER(ISNULL(us.[Status], N'ACTIVE')) IN (N'ACTIVE', N'A', N'1', N'Y', N'YES', N'EMPLOYED', N'CURRENT', N'PERMANENT') THEN 0 ELSE 1 END,
                      us.[EffectiveDate] DESC) AS u;
GO

/* =====================================================================================
   3. VALIDATION
   ===================================================================================== */
-- 3.1 Row count (must be equal)
SELECT StatementRows = (SELECT COUNT(*) FROM dbo.Petrol_Statements),
       ViewRows      = (SELECT COUNT(*) FROM dbo.FPD_vw_005_StatementUsers);

-- 3.2 Match quality
SELECT MatchType, Holders = COUNT(DISTINCT AccountHolder), Statements = COUNT(*)
FROM dbo.FPD_vw_005_StatementUsers GROUP BY MatchType;

-- 3.3 Account holders with NO user match (fix name in User_Details or statement)
SELECT AccountHolder, AccountNumber, Statements = COUNT(*)
FROM dbo.FPD_vw_005_StatementUsers WHERE MatchType = N'None'
GROUP BY AccountHolder, AccountNumber ORDER BY Statements DESC;

-- 3.4 Statement dates that could not be read (should be empty)
SELECT StatementDateRaw, Rows = COUNT(*)
FROM dbo.FPD_vw_005_StatementUsers WHERE StatementDate IS NULL
GROUP BY StatementDateRaw;

-- 3.5 Totals per statement date and department
SELECT StatementDateKey, Department,
       Statements = COUNT(*), StatementValue = SUM(StatementValue),
       SQLValue = SUM(SQLValue), BankCharges = SUM(BankCharges), Difference = SUM(ValueDifference)
FROM dbo.FPD_vw_005_StatementUsers
GROUP BY StatementDateKey, Department
ORDER BY StatementDateKey DESC, Department;

-- 3.6 Sample
SELECT TOP (50) * FROM dbo.FPD_vw_005_StatementUsers ORDER BY StatementDate DESC, AccountHolder;
GO
SET NOEXEC OFF;
GO
