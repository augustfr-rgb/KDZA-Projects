/*==============================================================================
  KDZA | TIMEBOOKING  -  01d_TB_Dashboard_AwayType.sql   (v1.5)
  Run in SSMS. Replaces 01_TB_Dashboard_SQL.sql v1.4 + 01c.
  Adds AbsenceType = Leave / Sick / Training / Trip / Other absence / '' (working)
     Source : dbo.TB_vw_005_BookingPBI  (AtWorkStatus, ServiceDescription, CustomerType)
  Creates/updates:
     dbo.TB_vw_010_DashboardData    (+ AbsenceType)
     dbo.TB_vw_011_DashboardLookup  (+ AbsenceType, LookupKey 'YYYY-MM|Division')
     dbo.TB_vw_012_DivisionList
==============================================================================*/
SET NOCOUNT ON;
GO

/*------------------------------------------------------------------------------
  STEP 0 (run first, once): see the real AtWorkStatus / service values so you can
  check the AbsenceType rules below.
------------------------------------------------------------------------------*/
SELECT AtWorkStatus, CustomerType, COUNT(*) AS Lines_, SUM(LineHours) AS Hours
FROM dbo.TB_vw_005_BookingPBI
GROUP BY AtWorkStatus, CustomerType
ORDER BY AtWorkStatus, CustomerType;

SELECT TOP (40) ServiceDescription, CustomerType, COUNT(*) AS Lines_
FROM dbo.TB_vw_005_BookingPBI
WHERE ServiceDescription LIKE N'%train%' OR ServiceDescription LIKE N'%course%'
   OR ServiceDescription LIKE N'%trip%'  OR ServiceDescription LIKE N'%travel%'
   OR ServiceDescription LIKE N'%leave%' OR ServiceDescription LIKE N'%sick%'
GROUP BY ServiceDescription, CustomerType
ORDER BY Lines_ DESC;
GO

/*------------------------------------------------------------------------------
  1. Dashboard data (one row per day / employee / customer / service / class / type)
------------------------------------------------------------------------------*/
CREATE OR ALTER VIEW dbo.TB_vw_010_DashboardData
AS
WITH src AS (
    SELECT
        CAST(c.WorkDate AS DATE)                                            AS WorkDate,
        ISNULL(NULLIF(LTRIM(RTRIM(c.EmployeeName)), N''), N'Unknown')       AS EmployeeName,
        ISNULL(NULLIF(c.Division, N''), N'Unassigned')                      AS Division,
        c.CustomerName                                                      AS CustomerName,
        ISNULL(NULLIF(LTRIM(RTRIM(c.ServiceDescription)), N''), N'Other')   AS ServiceType,
        c.BillingClass                                                      AS BillingClass,
        CAST(ISNULL(c.LineHours, 0) AS DECIMAL(9,2))                        AS Hours,
        CASE WHEN c.BillingClass = N'Billable' THEN 1 ELSE 0 END            AS IsBillable,
        CASE WHEN c.BillingClass = N'Absence' OR c.CustomerType = N'Absence'
             THEN 1 ELSE 0 END                                              AS IsAbsence,
        CASE WHEN c.CustomerType = N'External' THEN 1 ELSE 0 END            AS IsExternal,
        /* ---- Time-away type: order matters (first match wins) ----
           Customer training delivered to an EXTERNAL customer is work, not away.  */
        CASE
          WHEN c.AtWorkStatus LIKE N'%sick%'
            OR (c.CustomerType <> N'External' AND c.ServiceDescription LIKE N'%sick%')     THEN N'Sick'
          WHEN c.AtWorkStatus LIKE N'%study%' OR c.AtWorkStatus LIKE N'%train%'
            OR c.AtWorkStatus LIKE N'%course%'
            OR (c.CustomerType <> N'External' AND (c.ServiceDescription LIKE N'%training%'
                                                OR c.ServiceDescription LIKE N'%course%')) THEN N'Training'
          WHEN c.AtWorkStatus LIKE N'%trip%' OR c.AtWorkStatus LIKE N'%travel%'
            OR c.ServiceDescription LIKE N'%business trip%'
            OR c.ServiceDescription LIKE N'%travel%'                                       THEN N'Trip'
          WHEN c.AtWorkStatus LIKE N'%leave%'
            OR (c.CustomerType <> N'External' AND c.ServiceDescription LIKE N'%leave%')    THEN N'Leave'
          WHEN c.BillingClass = N'Absence' OR c.CustomerType = N'Absence'                  THEN N'Other absence'
          ELSE N''
        END                                                                 AS AbsenceType
    FROM dbo.TB_vw_005_BookingPBI AS c
    WHERE c.WorkDate IS NOT NULL
)
SELECT
    CONVERT(CHAR(7),  s.WorkDate, 126)  AS MonthKey,
    YEAR(s.WorkDate)                    AS BookingYear,
    MONTH(s.WorkDate)                   AS BookingMonthNo,
    DATENAME(MONTH, s.WorkDate)         AS BookingMonth,
    CONVERT(CHAR(10), s.WorkDate, 126)  AS WorkDate,
    s.EmployeeName, s.Division, s.CustomerName, s.ServiceType, s.BillingClass,
    CAST(SUM(s.Hours) AS DECIMAL(9,2))  AS Hours,
    MAX(s.IsBillable)                   AS IsBillable,
    MAX(s.IsAbsence)                    AS IsAbsence,
    MAX(s.IsExternal)                   AS IsExternal,
    s.AbsenceType
FROM src AS s
GROUP BY CONVERT(CHAR(7), s.WorkDate, 126),
         YEAR(s.WorkDate), MONTH(s.WorkDate), DATENAME(MONTH, s.WorkDate),
         CONVERT(CHAR(10), s.WorkDate, 126),
         s.EmployeeName, s.Division, s.CustomerName, s.ServiceType, s.BillingClass, s.AbsenceType;
GO

/*------------------------------------------------------------------------------
  2. Lookup view for Forms (LookupKey = 'YYYY-MM|Division' or 'YYYY-MM|All')
------------------------------------------------------------------------------*/
CREATE OR ALTER VIEW dbo.TB_vw_011_DashboardLookup
AS
SELECT  d.MonthKey + N'|' + k.DivisionKey AS LookupKey,
        d.BookingYear, d.BookingMonth, d.BookingMonthNo, d.MonthKey, k.DivisionKey,
        d.WorkDate, d.EmployeeName, d.Division, d.CustomerName, d.ServiceType,
        d.BillingClass, d.Hours, d.IsBillable, d.IsAbsence, d.IsExternal,
        d.AbsenceType
FROM dbo.TB_vw_010_DashboardData AS d
CROSS APPLY (VALUES (d.Division), (N'All')) AS k(DivisionKey);
GO
CREATE OR ALTER VIEW dbo.TB_vw_012_DivisionList
AS
SELECT DISTINCT Division FROM dbo.TB_vw_010_DashboardData WHERE Division IS NOT NULL;
GO
-- GRANT SELECT ON dbo.TB_vw_011_DashboardLookup TO [DOMAIN\svc_lfforms];
-- GRANT SELECT ON dbo.TB_vw_012_DivisionList    TO [DOMAIN\svc_lfforms];

/*------------------------------------------------------------------------------
  3. CHECKS for one month (compare with the dashboard)
------------------------------------------------------------------------------*/
DECLARE @k NVARCHAR(20) = N'2026-10|All';

-- Time away by type
SELECT AbsenceType, SUM(Hours) AS Hours, CAST(SUM(Hours) / 8.0 AS DECIMAL(9,1)) AS Days_,
       COUNT(DISTINCT EmployeeName) AS People
FROM dbo.TB_vw_011_DashboardLookup
WHERE LookupKey = @k AND AbsenceType <> N''
GROUP BY AbsenceType ORDER BY Hours DESC;

-- Customers served = distinct EXTERNAL customers with worked (non-absence) hours
SELECT COUNT(DISTINCT CustomerName) AS CustomersServed,
       COUNT(DISTINCT CASE WHEN IsBillable = 1 THEN CustomerName END) AS BilledCustomers
FROM dbo.TB_vw_011_DashboardLookup
WHERE LookupKey = @k AND IsExternal = 1 AND IsAbsence = 0 AND Hours > 0;

-- Top 10 customers
SELECT TOP (10) CustomerName, SUM(Hours) AS Hours,
       SUM(CASE WHEN IsBillable = 1 THEN Hours ELSE 0 END) AS BillableHours
FROM dbo.TB_vw_011_DashboardLookup
WHERE LookupKey = @k AND IsExternal = 1 AND IsAbsence = 0
GROUP BY CustomerName ORDER BY Hours DESC;
GO
