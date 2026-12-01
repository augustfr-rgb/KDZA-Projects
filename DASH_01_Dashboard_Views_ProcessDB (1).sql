/* =====================================================================
   KDZA - Process Request Hours Dashboard  |  DASH_01_Dashboard_Views.sql
   Target : ProcessDB  (run SCR_Database_Build.sql v3 on ProcessDB first)
   Each row is published twice: LookupKey = year and LookupKey = 'ALL',
   so one lookup condition (DASH_LookupKey = LookupKey) serves both.
   Dates as yyyy-MM-dd text, numbers as text with '.' decimals.
   ===================================================================== */
SET NOCOUNT ON;
GO
/* ---- Database: ProcessDB -------------------------------------------
   On-prem SQL Server: USE switches to ProcessDB.
   Azure SQL: USE cannot switch databases - connect SSMS directly to
   ProcessDB (Connect > Options > Connect to database = ProcessDB).
   The guard below stops every batch if you are not in ProcessDB.
   --------------------------------------------------------------------- */
USE [ProcessDB];
GO
DECLARE @CurrentDB sysname = DB_NAME();
IF @CurrentDB <> N'ProcessDB'
BEGIN
    RAISERROR(N'Wrong database (%s). Connect to ProcessDB and run again. Script stopped.', 16, 1, @CurrentDB) WITH NOWAIT;
    SET NOEXEC ON;
END
GO
IF COL_LENGTH(N'dbo.SCR_001_Request', N'RequestType') IS NULL
BEGIN
    RAISERROR(N'Run SCR_Database_Build.sql (v3) on ProcessDB first - dbo.SCR_001_Request.RequestType not found. Script stopped.', 16, 1) WITH NOWAIT;
    SET NOEXEC ON;
END
GO
/* R2 - requests */
CREATE OR ALTER VIEW dbo.SCR_vw_010_DashboardRequests
AS
WITH b AS (
    SELECT RequestRef,
           CASE WHEN RouteCode = 'NEW' THEN N'New process' ELSE N'Change' END   AS RequestType,
           ProcessName, RequestorName, Department,
           ISNULL(Developer, N'(unassigned)')                                    AS Developer,
           ISNULL(Priority, N'Medium')                                           AS Priority,
           CurrentStageName                                                      AS StageName,
           StatusText,
           CONVERT(CHAR(10), CreatedOn, 23)                                      AS CreatedDate,
           CAST(CreatedMonthNo AS VARCHAR(2))                                    AS CreatedMonthNo,
           CONVERT(CHAR(10), TargetDate, 23)                                     AS TargetDate,
           CONVERT(CHAR(10), COALESCE(WorkCompletionDate, CAST(ClosedOn AS DATE)), 23) AS CompletedDate,
           CAST(CAST(ConsultHours AS DECIMAL(9,2)) AS VARCHAR(20))               AS ConsultHours,
           CAST(CAST(HoursQuoted  AS DECIMAL(9,2)) AS VARCHAR(20))               AS HoursQuoted,
           CAST(CAST(HoursUsed    AS DECIMAL(9,2)) AS VARCHAR(20))               AS HoursUsed,
           HoursTarget, DateTarget, CreatedYear
    FROM dbo.SCR_vw_001_RequestHours
)
SELECT CAST(CreatedYear AS VARCHAR(4)) AS LookupKey, b.* FROM b
UNION ALL
SELECT 'ALL', b.* FROM b;
GO
/* R3 - hours log rows (keyed by the year the work was done) */
CREATE OR ALTER VIEW dbo.SCR_vw_011_DashboardHoursLog
AS
WITH l AS (
    SELECT RequestRef, CONVERT(CHAR(10), WorkDate, 23) AS WorkDate, CAST(CAST(Hours AS DECIMAL(6,2)) AS VARCHAR(10)) AS Hours,
           ISNULL(Activity, N'Other') AS Activity, ISNULL(Developer, N'(unassigned)') AS Developer, Department, WorkYear
    FROM dbo.SCR_vw_004_HoursLog
)
SELECT CAST(WorkYear AS VARCHAR(4)) AS LookupKey, l.* FROM l WHERE WorkYear IS NOT NULL
UNION ALL
SELECT 'ALL', l.* FROM l;
GO
/* R1 - year drop-down */
CREATE OR ALTER VIEW dbo.SCR_vw_012_DashboardYears
AS
SELECT YearValue, SortKey FROM (
    SELECT 'ALL' AS YearValue, 0 AS SortKey
    UNION SELECT CAST(CreatedYear AS VARCHAR(4)), 10000 - CreatedYear FROM dbo.SCR_vw_001_RequestHours
    UNION SELECT CAST(YEAR(SYSDATETIME()) AS VARCHAR(4)), 10000 - YEAR(SYSDATETIME())
) y;
GO
-- GRANT SELECT ON dbo.SCR_vw_010_DashboardRequests TO [lf_forms_user];
-- GRANT SELECT ON dbo.SCR_vw_011_DashboardHoursLog TO [lf_forms_user];
-- GRANT SELECT ON dbo.SCR_vw_012_DashboardYears    TO [lf_forms_user];
-- GRANT SELECT ON dbo.SCR_004_Setting              TO [lf_forms_user];
GO
SELECT * FROM dbo.SCR_vw_012_DashboardYears ORDER BY SortKey;
SELECT LookupKey, RequestType, COUNT(*) AS Requests, SUM(CAST(HoursQuoted AS DECIMAL(9,2))) AS Quoted, SUM(CAST(HoursUsed AS DECIMAL(9,2))) AS Used
FROM dbo.SCR_vw_010_DashboardRequests GROUP BY LookupKey, RequestType ORDER BY LookupKey, RequestType;
PRINT N'Dashboard views created.';
GO
SET NOEXEC OFF;
GO
