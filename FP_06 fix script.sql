/* =====================================================================================
   FP_06  FIX - category from the UID suffix + transaction dates without a year
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm  (after v3.0). Run the WHOLE file. Safe to re-run.
            ALTER keeps permissions, triggers and the cache tables as they are.

   FIX 1  CATEGORY
     [UID] is built by the statement import as  <Account>-<Reference>-<FUEL|OIL|TOLL>
     e.g. DN51HBGP-E0172028-OIL. That suffix is the category the import (and the form's
     Oil / Toll / Fuel lookups) use. [Sort] only holds the row number (1, 2, 3) and
     [Transaction Type] says FUEL even for oil, so the UID suffix now decides first.

   FIX 2  TRANSACTION DATE
     [Date] holds "28 October" with no year. SQL read the day as the YEAR
     ("23 November" -> 2023-11-01). The year now comes from the statement month;
     a date after the statement month moves back one year (December lines on a
     January statement).
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

ALTER VIEW dbo.FP_vw_000_PetrolLinesParse
AS
SELECT
    LineUID          = CAST(CONVERT(NVARCHAR(100), d.[UID]) AS NVARCHAR(100)),
    CardHolder       = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Name]), N''))) AS NVARCHAR(200)),
    AccountNumberRaw = CAST(a.AccRaw AS NVARCHAR(50)),
    LineAccKey       = ak.K,
    LineNameKey      = nk.K,
    StatementDateRaw = CAST(a.StmtRaw AS NVARCHAR(50)),
    StatementMonth   = m.StatementMonth,
    TxnDate          = td.D,
    TxnDay           = CAST(ISNULL(DATENAME(WEEKDAY, td.D), LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Date of Transaction]), N'')))) AS NVARCHAR(50)),
    Location         = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))) AS NVARCHAR(400)),
    TransactionType  = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N''))) AS NVARCHAR(200)),
    FuelType         = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N''))) AS NVARCHAR(100)),
    SortValue        = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N''))) AS NVARCHAR(100)),
    Category         = CAST(c.Category AS NVARCHAR(10)),
    Amount           = CAST(ISNULL(v.Amount, 0)     AS DECIMAL(18,2)),
    VAT              = CAST(ISNULL(v.VAT, 0)        AS DECIMAL(18,2)),
    BankChargeLine   = CAST(ISNULL(v.BankCharge, 0) AS DECIMAL(18,2)),
    Litres           = CAST(ISNULL(v.Litres, 0)     AS DECIMAL(18,3)),
    Mileage          = CAST(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Mileage]), N''))) AS NVARCHAR(50)),
    ProcessedRaw     = CAST(f.P AS NVARCHAR(50)),
    ClaimRaw         = CAST(f.C AS NVARCHAR(50)),
    IsClaimed        = CAST(CASE WHEN f.PYes = 1 OR f.CYes = 1 OR f.CRef <> N'' THEN 1 ELSE 0 END AS BIT),
    ClaimRef         = CAST(f.CRef AS NVARCHAR(50)),
    PrivateFlag      = CAST(pv.PFlag AS BIT),
    PrivateAmount    = pv.PAmt,
    BusinessAmount   = CAST(ISNULL(v.Amount, 0) - pv.PAmt AS DECIMAL(18,2)),
    IsPrivate        = CAST(CASE WHEN pv.PAmt <> 0 THEN 1 ELSE 0 END AS BIT)
FROM dbo.[Petrol Details] AS d
CROSS APPLY (SELECT AccRaw  = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Account Number]), N''))),
                    StmtRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Statement Date]), N''))),
                    DateRaw = LTRIM(RTRIM(REPLACE(ISNULL(CONVERT(NVARCHAR(50), d.[Date]), N''), NCHAR(160), N' '))),
                    UidUp   = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[UID]), N''))))) AS a
CROSS APPLY dbo.FP_tf_002_AccountKey(CONVERT(NVARCHAR(100), d.[Account Number])) AS ak
CROSS APPLY dbo.FP_tf_003_NameKey(CONVERT(NVARCHAR(200), d.[Name]))              AS nk
/* statement month from [Statement Date] */
CROSS APPLY dbo.FP_tf_001_ParseDate(a.StmtRaw) AS sd
CROSS APPLY (SELECT SM = CASE WHEN sd.D IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(sd.D), MONTH(sd.D), 1) END) AS sm
/* FIX 2: "28 October" (day + month name, no year) -> year from the statement month */
CROSS APPLY (SELECT HasYear = CASE WHEN a.DateRaw LIKE N'%[12][0-9][0-9][0-9]%' OR a.DateRaw NOT LIKE N'%[A-Za-z]%' THEN 1 ELSE 0 END,
                    DayNo   = TRY_CONVERT(INT, LEFT(a.DateRaw, CHARINDEX(N' ', a.DateRaw + N' ') - 1)),
                    MonPos  = CHARINDEX(UPPER(LEFT(LTRIM(SUBSTRING(a.DateRaw, CHARINDEX(N' ', a.DateRaw + N' ') + 1, 50)), 3)),
                                        N'JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC')) AS dp
CROSS APPLY (SELECT MonNo = CASE WHEN dp.MonPos > 0 AND (dp.MonPos - 1) % 3 = 0 THEN (dp.MonPos + 2) / 3 END) AS mn
CROSS APPLY dbo.FP_tf_001_ParseDate(CASE WHEN dp.HasYear = 1 THEN a.DateRaw END) AS fy
CROSS APPLY (SELECT Guess = CASE WHEN dp.HasYear = 0 AND sm.SM IS NOT NULL AND mn.MonNo IS NOT NULL
                                  AND dp.DayNo BETWEEN 1 AND 31
                                 THEN TRY_CONVERT(DATE, CONVERT(CHAR(4), YEAR(sm.SM)) + RIGHT(N'0' + CONVERT(NVARCHAR(2), mn.MonNo), 2)
                                                        + RIGHT(N'0' + CONVERT(NVARCHAR(2), dp.DayNo), 2), 112) END) AS g
CROSS APPLY (SELECT D = CASE WHEN dp.HasYear = 1 THEN fy.D
                             WHEN g.Guess > EOMONTH(sm.SM) THEN DATEADD(YEAR, -1, g.Guess)
                             ELSE g.Guess END) AS td
CROSS APPLY (SELECT StatementMonth = COALESCE(sm.SM,
                         CASE WHEN td.D IS NOT NULL THEN DATEFROMPARTS(YEAR(td.D), MONTH(td.D), 1) END)) AS m
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Amount]))       AS mA
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[VAT]))          AS mV
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Bank Charges])) AS mB
CROSS APPLY dbo.FP_tf_004_ToMoney(CONVERT(NVARCHAR(100), d.[Litres]))       AS mL
CROSS APPLY (SELECT Amount     = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Amount]),       mA.V),
                    VAT        = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[VAT]),          mV.V),
                    BankCharge = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Bank Charges]), mB.V),
                    Litres     = COALESCE(TRY_CONVERT(DECIMAL(18,3), d.[Litres]),       mL.V)) AS v
CROSS APPLY (SELECT so = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N'')))),
                    tt = UPPER(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N'') + N'|' + ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N'')),
                    lo = UPPER(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))) AS t
CROSS APPLY (SELECT Category = CASE
                    /* FIX 1: category from the UID suffix (same as the import + form lookups) */
                    WHEN a.UidUp LIKE N'%-OIL'                                      THEN N'OIL'
                    WHEN a.UidUp LIKE N'%-TOLL'                                     THEN N'TOLL'
                    WHEN a.UidUp LIKE N'%-FUEL' OR a.UidUp LIKE N'%-PETROL'         THEN N'FUEL'
                    WHEN a.UidUp LIKE N'%-BANK%'                                    THEN N'BANK'
                    /* fall-backs (unchanged) for UIDs without a suffix */
                    WHEN t.so IN (N'FUEL', N'PETROL', N'DIESEL')                    THEN N'FUEL'
                    WHEN t.so IN (N'OIL', N'OILS', N'LUBRICANTS')                   THEN N'OIL'
                    WHEN t.so IN (N'TOLL', N'TOLLS', N'TOLLGATE', N'TOLL GATE')     THEN N'TOLL'
                    WHEN t.so LIKE N'%BANK%' OR t.so LIKE N'%CHARGE%'               THEN N'BANK'
                    WHEN t.tt LIKE N'%TOLL%' OR t.lo LIKE N'%TOLL%'                 THEN N'TOLL'
                    WHEN t.tt LIKE N'%BANK%' OR t.tt LIKE N'%CHARGE%' OR t.tt LIKE N'%FEE%' THEN N'BANK'
                    WHEN t.tt LIKE N'%OIL%'  OR t.tt LIKE N'%LUBRI%'                THEN N'OIL'
                    WHEN t.tt LIKE N'%FUEL%' OR t.tt LIKE N'%PETROL%' OR t.tt LIKE N'%DIESEL%'
                      OR t.tt LIKE N'%UNLEAD%' OR ISNULL(v.Litres, 0) > 0           THEN N'FUEL'
                    ELSE N'OTHER' END) AS c
CROSS APPLY (SELECT P = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Processed]), N'')))),
                    C = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Claim]), N'')))) AS f0
CROSS APPLY (SELECT P    = f0.P,
                    C    = f0.C,
                    PYes = CASE WHEN f0.P IN (N'1', N'Y', N'YES', N'TRUE', N'PROCESSED', N'CLAIMED', N'SUBMITTED',
                                              N'APPROVED', N'DONE', N'COMPLETE', N'COMPLETED') THEN 1 ELSE 0 END,
                    CYes = CASE WHEN UPPER(f0.C) IN (N'1', N'Y', N'YES', N'TRUE', N'CLAIMED', N'SUBMITTED', N'APPROVED') THEN 1 ELSE 0 END,
                    CRef = CASE WHEN UPPER(f0.C) IN (N'', N'0', N'N', N'NO', N'FALSE', N'NULL', N'PENDING', N'NEW',
                                                     N'1', N'Y', N'YES', N'TRUE', N'CLAIMED', N'SUBMITTED', N'APPROVED')
                                THEN N'' ELSE f0.C END) AS f
CROSS APPLY (SELECT PFlag = CASE WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN 1 ELSE 0 END,
                    PAmt  = CAST(CASE WHEN d.[Private Amount] IS NOT NULL THEN d.[Private Amount]
                                      WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN ISNULL(v.Amount, 0)
                                      ELSE 0 END AS DECIMAL(18,2))) AS pv;
GO

/* rebuild the cache so stored rows use the new rules */
EXEC dbo.FP_usp_000_RefreshCache;
PRINT N'FP_06: view altered and cache rebuilt.';
GO

/* ---------- CHECK: DN51HBGP - expect OIL for the -OIL line and dates 2026-10-28 / 2026-11-16 / 2026-11-23 */
SELECT LineUID, StatementMonth, TxnDate, TxnDay, Category, Amount, MatchType
FROM dbo.FP_LineCache
WHERE LineAccKey = N'DN51HBGP'
ORDER BY StatementMonth, TxnDate;

/* ---------- CHECK: category split across all lines (OTHER should be empty) */
SELECT Suffix = RIGHT(LineUID, CHARINDEX(N'-', REVERSE(LineUID) + N'-') - 1), Category, Lines = COUNT(*)
FROM dbo.FP_LineCache
GROUP BY RIGHT(LineUID, CHARINDEX(N'-', REVERSE(LineUID) + N'-') - 1), Category
ORDER BY Suffix, Category;

/* ---------- CHECK: dates that still could not be read */
SELECT TOP (50) d.[UID], d.[Date], d.[Statement Date]
FROM dbo.[Petrol Details] AS d
JOIN dbo.FP_LineCache AS c ON c.LineUID = CONVERT(NVARCHAR(100), d.[UID])
WHERE c.TxnDate IS NULL;
GO
