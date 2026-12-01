/*==============================================================================
  01c_TB_Dashboard_LookupKey.sql  - run AFTER 01_TB_Dashboard_SQL.sql (v1.4)
  Replaces 01b. Adds ONE combined lookup column so Forms runs the lookup once,
  only when the user clicks "Show data".
     LookupKey = 'YYYY-MM|Division'   e.g. '2026-10|All'  or  '2026-10|ECM'
  (built from the month NUMBER, so it does not depend on SQL language settings)
==============================================================================*/
SET NOCOUNT ON;
GO
CREATE OR ALTER VIEW dbo.TB_vw_011_DashboardLookup
AS
SELECT  d.MonthKey + N'|' + k.DivisionKey AS LookupKey,      -- Forms lookup condition
        d.BookingYear, d.BookingMonth, d.BookingMonthNo, d.MonthKey, k.DivisionKey,
        d.WorkDate, d.EmployeeName, d.Division, d.CustomerName, d.ServiceType,
        d.BillingClass, d.Hours, d.IsBillable, d.IsAbsence, d.IsExternal
FROM dbo.TB_vw_010_DashboardData AS d
CROSS APPLY (VALUES (d.Division), (N'All')) AS k(DivisionKey);
GO
CREATE OR ALTER VIEW dbo.TB_vw_012_DivisionList
AS
SELECT DISTINCT Division FROM dbo.TB_vw_010_DashboardData WHERE Division IS NOT NULL;
GO
-- GRANT SELECT ON dbo.TB_vw_011_DashboardLookup TO [DOMAIN\svc_lfforms];
-- GRANT SELECT ON dbo.TB_vw_012_DivisionList    TO [DOMAIN\svc_lfforms];

/* Check: keys available and row counts (what "Show data" will return) */
SELECT LookupKey, COUNT(*) AS LookupRows, SUM(Hours) AS Hours
FROM dbo.TB_vw_011_DashboardLookup
GROUP BY LookupKey
ORDER BY LookupKey DESC;
GO
