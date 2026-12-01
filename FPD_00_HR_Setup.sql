/* =====================================================================================
   FPD - FNB Petrol Card Dashboard  |  HR database setup  v1.2
   -------------------------------------------------------------------------------------
   RUN THIS FIRST - in SSMS connected to database:  az-san-data-hr
   (Azure SQL does not support USE <db>; pick the database in the SSMS drop-down.)

   Creates (safe to re-run):
     1. dbo.FPD_HR_vw_UserDetails   - clean, fixed-shape view over User_Details
                                      (all columns nvarchar so the ECM link never breaks)
     2. FPD_HR_Reader               - contained read-only user used by the ECM database
     3. SELECT permission on the view for FPD_HR_Reader

   >>> The password below MUST match @HrPassword in FPD_01_Petrol_Dashboard_Build_v1.2.sql
   >>> Password rules (Msg 40632): 8+ chars, upper + lower + number + symbol.
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOEXEC OFF;
GO

PRINT N'Connected to database: ' + DB_NAME();
IF DB_NAME() NOT LIKE N'%hr%'
    PRINT N'WARNING: this does not look like the HR database. Expected az-san-data-hr.';
GO

/* =====================================================================================
   1. BUILD dbo.FPD_HR_vw_UserDetails  (auto-maps your real column names)
   ===================================================================================== */
DECLARE @db sysname = DB_NAME();
DECLARE @objId int, @src nvarchar(400), @sql nvarchar(max), @sel nvarchar(max) = N'';

SELECT TOP (1) @objId = o.object_id,
               @src   = QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name)
FROM sys.objects AS o
WHERE o.type IN ('U', 'V')
  AND o.name IN (N'User_Details', N'User Details', N'UserDetails')
ORDER BY CASE WHEN o.schema_id = SCHEMA_ID(N'dbo') THEN 0 ELSE 1 END,
         CASE o.name WHEN N'User_Details' THEN 0 WHEN N'User Details' THEN 1 ELSE 2 END;

IF @objId IS NULL
BEGIN
    RAISERROR(N'No User_Details table or view found in [%s]. Connect to az-san-data-hr and run again. Script stopped.', 16, 1, @db);
    SET NOEXEC ON;
END

PRINT N'User details source: ' + ISNULL(@src, N'(none)');

DECLARE @map TABLE (TargetCol sysname, Pri int, Candidate sysname);
INSERT @map (TargetCol, Pri, Candidate) VALUES
 (N'Name',1,N'Name'),(N'Name',2,N'Full Name'),(N'Name',3,N'FullName'),(N'Name',4,N'Employee Name'),(N'Name',5,N'Display Name'),(N'Name',6,N'DisplayName'),
 (N'Login',1,N'Login'),(N'Login',2,N'UserName'),(N'Login',3,N'User Name'),(N'Login',4,N'Username'),
 (N'Email',1,N'Email'),(N'Email',2,N'E-mail'),(N'Email',3,N'Email Address'),(N'Email',4,N'EmailAddress'),
 (N'Department',1,N'Department'),(N'Department',2,N'Dept'),(N'Department',3,N'Department Name'),(N'Department',4,N'Division'),
 (N'ManName',1,N'Man Name'),(N'ManName',2,N'Manager Name'),(N'ManName',3,N'ManagerName'),(N'ManName',4,N'Manager'),
 (N'JobTitle',1,N'Job_Title'),(N'JobTitle',2,N'Job Title'),(N'JobTitle',3,N'JobTitle'),(N'JobTitle',4,N'Position'),
 (N'StaffNumber',1,N'Staff Number'),(N'StaffNumber',2,N'StaffNumber'),(N'StaffNumber',3,N'Staff_Number'),(N'StaffNumber',4,N'Employee Number'),(N'StaffNumber',5,N'EmployeeNumber'),
 (N'Status',1,N'Status'),(N'Status',2,N'Employee Status'),(N'Status',3,N'EmployeeStatus'),
 (N'EffectiveDate',1,N'Effective Date'),(N'EffectiveDate',2,N'EffectiveDate'),(N'EffectiveDate',3,N'Effective_Date'),(N'EffectiveDate',4,N'Start Date');

DECLARE @targets TABLE (Ord int, TargetCol sysname, Len int, IsDate bit);
INSERT @targets VALUES (1,N'Name',200,0),(2,N'Login',200,0),(3,N'Email',200,0),(4,N'Department',200,0),
                       (5,N'ManName',200,0),(6,N'JobTitle',200,0),(7,N'StaffNumber',50,0),(8,N'Status',50,0),
                       (9,N'EffectiveDate',30,1);

DECLARE @i int = 1, @t sysname, @len int, @isDate bit, @col sysname, @typ sysname,
        @fn sysname, @ln sysname, @expr nvarchar(max), @L nvarchar(10);
WHILE @i <= 9
BEGIN
    SELECT @t = TargetCol, @len = Len, @isDate = IsDate FROM @targets WHERE Ord = @i;
    SELECT @col = NULL, @typ = NULL, @expr = NULL, @fn = NULL, @ln = NULL, @L = CAST(@len AS nvarchar(10));

    SELECT TOP (1) @col = c.name, @typ = TYPE_NAME(c.system_type_id)
    FROM @map AS m
    JOIN sys.columns AS c ON c.object_id = @objId AND c.name = m.Candidate
    WHERE m.TargetCol = @t
    ORDER BY m.Pri;

    IF @col IS NULL AND @t = N'Name'      -- no full-name column: try First Name + Surname
    BEGIN
        SELECT TOP (1) @fn = c.name FROM sys.columns AS c
        WHERE c.object_id = @objId AND c.name IN (N'First Name', N'FirstName', N'First_Name', N'Known As', N'KnownAs')
        ORDER BY CASE WHEN c.name LIKE N'Known%' THEN 1 ELSE 0 END;
        SELECT TOP (1) @ln = c.name FROM sys.columns AS c
        WHERE c.object_id = @objId AND c.name IN (N'Surname', N'Last Name', N'LastName', N'Last_Name');
        IF @fn IS NOT NULL AND @ln IS NOT NULL
            SET @expr = N'CAST(NULLIF(LTRIM(RTRIM(CONCAT(LTRIM(RTRIM(CONVERT(nvarchar(100), s.' + QUOTENAME(@fn)
                      + N'))), N'' '', LTRIM(RTRIM(CONVERT(nvarchar(100), s.' + QUOTENAME(@ln) + N')))))), N'''') AS nvarchar(200))';
    END

    IF @expr IS NULL
    BEGIN
        IF @col IS NULL
            SET @expr = N'CAST(NULL AS nvarchar(' + @L + N'))';
        ELSE IF @isDate = 1 AND @typ IN (N'date', N'datetime', N'datetime2', N'smalldatetime', N'datetimeoffset')
            SET @expr = N'CAST(CONVERT(char(10), CONVERT(date, s.' + QUOTENAME(@col) + N'), 23) AS nvarchar(30))';
        ELSE
            SET @expr = N'CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(' + @L + N'), s.' + QUOTENAME(@col) + N'))), N'''') AS nvarchar(' + @L + N'))';
    END

    PRINT N'  ' + @t + N'  <-  ' + COALESCE(@col, @fn + N' + ' + @ln, N'(not found - NULL)');
    SET @sel += CASE WHEN @i = 1 THEN N'' ELSE N',' + CHAR(13) + CHAR(10) END
              + N'    ' + QUOTENAME(@t) + N' = ' + @expr;
    SET @i += 1;
END

SET @sql = N'CREATE OR ALTER VIEW dbo.FPD_HR_vw_UserDetails' + CHAR(13) + CHAR(10)
         + N'AS' + CHAR(13) + CHAR(10)
         + N'/* Built by FPD_00_HR_Setup v1.2 - source: ' + @src + N' */' + CHAR(13) + CHAR(10)
         + N'SELECT' + CHAR(13) + CHAR(10) + @sel + CHAR(13) + CHAR(10)
         + N'FROM ' + @src + N' AS s;';
EXEC sys.sp_executesql @sql;
PRINT N'dbo.FPD_HR_vw_UserDetails created.';
GO

/* =====================================================================================
   2. READ-ONLY USER FOR THE ECM DATABASE LINK  (change password in BOTH scripts)
   ===================================================================================== */
IF DATABASE_PRINCIPAL_ID(N'FPD_HR_Reader') IS NULL
    CREATE USER FPD_HR_Reader WITH PASSWORD = N'Kdza#Fpd2026!HrRead';
ELSE
    ALTER USER FPD_HR_Reader WITH PASSWORD = N'Kdza#Fpd2026!HrRead';
GO
GRANT SELECT ON dbo.FPD_HR_vw_UserDetails TO FPD_HR_Reader;
GO

/* =====================================================================================
   3. CHECK
   ===================================================================================== */
SELECT TotalUsers      = COUNT(*),
       WithDepartment  = SUM(CASE WHEN Department IS NOT NULL THEN 1 ELSE 0 END),
       Departments     = COUNT(DISTINCT Department)
FROM dbo.FPD_HR_vw_UserDetails;

SELECT TOP (20) * FROM dbo.FPD_HR_vw_UserDetails ORDER BY [Name];
GO
SET NOEXEC OFF;
GO
