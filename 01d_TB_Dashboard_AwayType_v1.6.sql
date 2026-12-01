/*==============================================================================
  KDZA | TIMEBOOKING  -  01d_TB_Dashboard_AwayType.sql   (v1.6)
  Run in SSMS. Replaces v1.5.
  v1.6 : CustomerName '(Not captured)' / NULL / blank  ->  'KDZA_Internal'
         and treated as Internal + Non-Billable (IsBillable = 0, IsExternal = 0).
         Absence lines (leave / sick) with no customer stay 'Absence'.
  Source : dbo.TB_vw_005_BookingPBI
  Creates/updates:
     dbo.TB_vw_010_DashboardData
     dbo.TB_vw_011_DashboardLookup  (LookupKey 'YYYY-MM|Division')
     dbo.TB_vw_012_DivisionList
==============================================================================*/
SET NOCOUNT ON;
GO

/*------------------------------------------------------------------------------
  STEP 0 (optional): how many lines have no customer captured
------------------------------------------------------------------------------*/
SELECT CustomerType, BillingClass, COUNT(*) AS Lines_, SUM(LineHours) AS Hours
FROM dbo.TB_vw_005_BookingPBI
WHERE ISNULL(LTRIM(RTRIM(CustomerName)), N'') IN (N'', N'(Not captured)')
GROUP BY CustomerType, BillingClass
ORDER BY CustomerType, BillingClass;
GO

/*------------------------------------------------------------------------------
  1. Dashboard data
------------------------------------------------------------------------------*/
CREATE OR ALTER VIEW dbo.TB_vw_010_DashboardData
AS
WITH base AS (
    SELECT  c.*,
            /* 1 = no customer captured -> book to KDZA_Internal */
            CASE WHEN ISNULL(LTRIM(RTRIM(c.CustomerName)), N'') IN (N'', N'(Not captured)')
                 THEN 1 ELSE 0 END                                          AS NoCustomer,
            CASE WHEN c.BillingClass = N'Absence' OR c.CustomerType = N'Absence'
                 THEN 1 ELSE 0 END                                          AS AbsFlag
    FROM dbo.TB_vw_005_BookingPBI AS c
    WHERE c.WorkDate IS NOT NULL
),
src AS (
    SELECT
        CAST(b.WorkDate AS DATE)                                            AS WorkDate,
        ISNULL(NULLIF(LTRIM(RTRIM(b.EmployeeName)), N''), N'Unknown')       AS EmployeeName,
        ISNULL(NULLIF(b.Division, N''), N'Unassigned')                      AS Division,

        /* ---- Customer: '(Not captured)' -> KDZA_Internal ---- */
        CASE WHEN b.NoCustomer = 1 THEN N'KDZA_Internal'
             ELSE LTRIM(RTRIM(b.CustomerName)) END                          AS CustomerName,

        ISNULL(NULLIF(LTRIM(RTRIM(b.ServiceDescription)), N''), N'Other')   AS ServiceType,

        /* ---- Billing: no customer -> Non-Billable (absence stays Absence) ---- */
        CASE WHEN b.AbsFlag = 1                      THEN N'Absence'
             WHEN b.NoCustomer = 1                   THEN N'Non-Billable'
             ELSE b.BillingClass END                                        AS BillingClass,

        CAST(ISNULL(b.LineHours, 0) AS DECIMAL(9,2))                        AS Hours,

        CASE WHEN b.NoCustomer = 1 OR b.AbsFlag = 1  THEN 0
             WHEN b.BillingClass = N'Billable'       THEN 1
             ELSE 0 END                                                     AS IsBillable,

        b.AbsFlag                                                           AS IsAbsence,

        CASE WHEN b.NoCustomer = 1                   THEN 0      -- internal, not external
             WHEN b.CustomerType = N'External'       THEN 1
             ELSE 0 END                                                     AS IsExternal,

        /* ---- Time-away type (dashboard JS v1.5 also derives this from ServiceType) ---- */
        CASE
          WHEN b.AtWorkStatus LIKE N'%sick%'
            OR (b.CustomerType <> N'External' AND b.ServiceDescription LIKE N'%sick%')     THEN N'Sick'
          WHEN b.AtWorkStatus LIKE N'%study%' OR b.AtWorkStatus LIKE N'%train%'
            OR b.AtWorkStatus LIKE N'%course%'
            OR (b.CustomerType <> N'External' AND (b.ServiceDescription LIKE N'%training%'
                                                OR b.ServiceDescription LIKE N'%course%')) THEN N'Training'
          WHEN b.AtWorkStatus LIKE N'%trip%' OR b.AtWorkStatus LIKE N'%travel%'
            OR b.ServiceDescription LIKE N'%business trip%'
            OR b.ServiceDescription LIKE N'%travel%'                                       THEN N'Trip'
          WHEN b.AtWorkStatus LIKE N'%leave%'
            OR (b.CustomerType <> N'External' AND b.ServiceDescription LIKE N'%leave%')    THEN N'Leave'
          WHEN b.AbsFlag = 1                                                               THEN N'Other absence'
          ELSE N''
        END                                                                 AS AbsenceType
    FROM base AS b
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
  3. CHECKS
------------------------------------------------------------------------------*/
-- a) '(Not captured)' must be gone (expect 0 rows)
SELECT COUNT(*) AS NotCapturedRows
FROM dbo.TB_vw_010_DashboardData
WHERE CustomerName = N'(Not captured)' OR CustomerName IS NULL OR CustomerName = N'';

-- b) KDZA_Internal lines: must be Non-Billable / Absence, IsBillable = 0, IsExternal = 0
SELECT BillingClass, IsBillable, IsExternal, COUNT(*) AS Rows_, SUM(Hours) AS Hours
FROM dbo.TB_vw_010_DashboardData
WHERE CustomerName = N'KDZA_Internal'
GROUP BY BillingClass, IsBillable, IsExternal;

-- c) One month summary (compare with the dashboard)
DECLARE @k NVARCHAR(20) = N'2026-10|All';
SELECT COUNT(DISTINCT CASE WHEN IsExternal = 1 AND IsAbsence = 0 AND Hours > 0 THEN CustomerName END) AS ExternalCustomersServed,
       SUM(CASE WHEN IsAbsence = 0 THEN Hours ELSE 0 END)                      AS WorkedHours,
       SUM(CASE WHEN IsAbsence = 0 AND IsBillable = 1 THEN Hours ELSE 0 END)   AS BillableHours
FROM dbo.TB_vw_011_DashboardLookup
WHERE LookupKey = @k;
GO
