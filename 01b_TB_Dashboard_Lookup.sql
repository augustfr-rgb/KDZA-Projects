/*==============================================================================
  01b_TB_Dashboard_Lookup.sql  - run AFTER 01_TB_Dashboard_SQL.sql (v1.4)
  TB_vw_011_DashboardLookup : every row twice - once with its own Division and
                              once with DivisionKey = 'All', so the Forms lookup
                              can use ONE rule for "All divisions" and a single division.
  TB_vw_012_DivisionList    : distinct divisions for the Division slicer.
==============================================================================*/
SET NOCOUNT ON;
GO
CREATE OR ALTER VIEW dbo.TB_vw_011_DashboardLookup
AS
SELECT  d.BookingYear, d.BookingMonth, d.BookingMonthNo, d.MonthKey,
        k.DivisionKey,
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

/* Check: what the lookup returns for October 2026, all divisions and per division */
SELECT DivisionKey, COUNT(*) AS LookupRows, SUM(Hours) AS Hours
FROM dbo.TB_vw_011_DashboardLookup
WHERE BookingYear = 2026 AND BookingMonth = N'October'
GROUP BY DivisionKey ORDER BY DivisionKey;
GO
