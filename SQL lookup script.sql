/* =====================================================================
   KDZA - Process Request v3 | Process drop-down lookup source
   Database : ProcessDB   (connect to ProcessDB before running - no USE,
                           so it also runs on Azure SQL)
   Creates  : dbo.SCR_Processes            master list of process names
              dbo.SCR_vw_014_ProcessNames  active names for the lookup rule
   Safe to rerun: table is created only if missing; seed only adds names
   that are not there yet; the view is dropped and recreated.
   ===================================================================== */
SET NOCOUNT ON;
IF DB_NAME() <> N'ProcessDB'
BEGIN
    RAISERROR(N'Connect to the ProcessDB database before running this script.', 16, 1);
    SET NOEXEC ON;
END
GO

/* ---------- 1. Master table ---------- */
IF OBJECT_ID(N'dbo.SCR_Processes', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.SCR_Processes
    (
        ProcessID     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SCR_Processes PRIMARY KEY,
        ProcessName   NVARCHAR(200)     NOT NULL,
        Department    NVARCHAR(100)     NULL,
        ProcessOwner  NVARCHAR(100)     NULL,
        IsActive      BIT               NOT NULL CONSTRAINT DF_SCR_Processes_IsActive DEFAULT (1),
        SortOrder     INT               NOT NULL CONSTRAINT DF_SCR_Processes_SortOrder DEFAULT (100),
        CreatedOn     DATETIME2(0)      NOT NULL CONSTRAINT DF_SCR_Processes_CreatedOn DEFAULT (SYSDATETIME()),
        CONSTRAINT UQ_SCR_Processes_Name UNIQUE (ProcessName)
    );
    PRINT N'dbo.SCR_Processes created.';
END
ELSE PRINT N'dbo.SCR_Processes already exists - kept.';
GO

/* ---------- 2. Seed: add process names already used on requests ---------- */
IF OBJECT_ID(N'dbo.SCR_vw_010_DashboardRequests', N'V') IS NOT NULL
BEGIN
    EXEC (N'
    INSERT INTO dbo.SCR_Processes (ProcessName)
    SELECT DISTINCT LTRIM(RTRIM(r.ProcessName))
    FROM dbo.SCR_vw_010_DashboardRequests AS r
    WHERE NULLIF(LTRIM(RTRIM(r.ProcessName)), N'''') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dbo.SCR_Processes p
                      WHERE p.ProcessName = LTRIM(RTRIM(r.ProcessName)));');
    PRINT N'Seeded from SCR_vw_010_DashboardRequests: ' + CAST(@@ROWCOUNT AS NVARCHAR(10)) + N' row(s).';
END
GO

/* Add your own processes here (edit / extend the list, then rerun) */
INSERT INTO dbo.SCR_Processes (ProcessName, Department)
SELECT v.ProcessName, v.Department
FROM (VALUES
    (N'Petrol and Fleet Card Claims', N'Finance'),
    (N'Time Booking',                 N'Content Solutions'),
    (N'Purchase Inquiry',             N'Procurement'),
    (N'Asset Lifecycle',              N'IT'),
    (N'Employee Onboarding',          N'HR'),
    (N'Direct Sales',                 N'Sales')
) AS v (ProcessName, Department)
WHERE NOT EXISTS (SELECT 1 FROM dbo.SCR_Processes p WHERE p.ProcessName = v.ProcessName);
GO

/* ---------- 3. Lookup view ---------- */
IF OBJECT_ID(N'dbo.SCR_vw_014_ProcessNames', N'V') IS NOT NULL
    DROP VIEW dbo.SCR_vw_014_ProcessNames;
GO
CREATE VIEW dbo.SCR_vw_014_ProcessNames
AS
SELECT  p.ProcessID,
        p.ProcessName,
        p.Department,
        p.ProcessOwner,
        p.SortOrder
FROM dbo.SCR_Processes AS p
WHERE p.IsActive = 1;
GO

/* ---------- 4. Check ---------- */
SELECT ProcessID, ProcessName, Department, SortOrder
FROM dbo.SCR_vw_014_ProcessNames
ORDER BY SortOrder, ProcessName;
GO
SET NOEXEC OFF;
GO

/* ---------- Optional: Workflow "Custom Query" after a NEW process is closed ----------
   Adds the new process to the list so it can be picked on future change requests.
   Parameter @ProcessName = %(GetSCRVariables_SCR_Process)

   IF NOT EXISTS (SELECT 1 FROM dbo.SCR_Processes WHERE ProcessName = LTRIM(RTRIM(@ProcessName)))
       INSERT INTO dbo.SCR_Processes (ProcessName) VALUES (LTRIM(RTRIM(@ProcessName)));
   --------------------------------------------------------------------------------------- */
