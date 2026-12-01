/* =====================================================================================
   FP_07  FIX - category from Fuel Type / Transaction Type (NOT from UID or Location)
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm. Run the WHOLE file. Safe to re-run.
            Replaces FP_06 (keeps its transaction-date fix). ALTER keeps permissions,
            triggers and cache tables.

   PROBLEM
     DN51HBGP-E0172028-OIL is a PETROL purchase (Fuel Type PETROL, 36.42 litres) at
     "AFRICA ENEGY OILS(PTY)LTD". The statement import gave it the -OIL suffix,
     most likely because the merchant name contains "OIL". FP_06 trusted that suffix,
     and the form's Oil lookup uses it too.

   FIX
     1. Category rule (one rule for everything), in this order:
          Transaction Type TOLL                       -> TOLL
          Transaction Type BANK / CHARGE / FEE        -> BANK
          Fuel Type PETROL / DIESEL / UNLEADED        -> FUEL
          Fuel Type or Transaction Type OIL / LUBRI   -> OIL
          UID suffix -OIL / -TOLL / -FUEL             -> fallback only
          Litres > 0 or Transaction Type FUEL         -> FUEL
        Location (merchant name) is NO LONGER used.
     2. New view dbo.FP_vw_003_FormLines for the form's Fuel / Oil / Toll lookups,
        so the form tables and the Last-month card use the SAME category.
     3. Lists every line whose UID suffix disagrees with the real category, and
        searches the database for the import code that builds the UID.
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

/* =====================================================================================
   1. PARSE VIEW - new category rule + FP_06 date fix
   ===================================================================================== */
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
/* statement month */
CROSS APPLY dbo.FP_tf_001_ParseDate(a.StmtRaw) AS sd
CROSS APPLY (SELECT SM = CASE WHEN sd.D IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(sd.D), MONTH(sd.D), 1) END) AS sm
/* "28 October" (no year) -> year from the statement month */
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
CROSS APPLY (SELECT tt = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N'')))),
                    ft = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N''))))) AS t
CROSS APPLY (SELECT Category = CASE
                    /* 1) real transaction data first */
                    WHEN t.tt LIKE N'%TOLL%'                                          THEN N'TOLL'
                    WHEN t.tt LIKE N'%BANK%' OR t.tt LIKE N'%CHARGE%' OR t.tt LIKE N'%FEE%' THEN N'BANK'
                    WHEN t.ft LIKE N'%PETROL%' OR t.ft LIKE N'%DIESEL%' OR t.ft LIKE N'%UNLEAD%'
                      OR t.ft IN (N'ULP', N'LRP', N'93', N'95', N'D50', N'D500', N'50PPM', N'500PPM') THEN N'FUEL'
                    WHEN t.ft LIKE N'%OIL%' OR t.ft LIKE N'%LUBRI%'
                      OR t.tt LIKE N'%OIL%' OR t.tt LIKE N'%LUBRI%'                   THEN N'OIL'
                    /* 2) UID suffix only when the data above says nothing */
                    WHEN a.UidUp LIKE N'%-TOLL'                                       THEN N'TOLL'
                    WHEN a.UidUp LIKE N'%-OIL'  AND ISNULL(v.Litres, 0) = 0           THEN N'OIL'
                    /* 3) litres / generic fuel */
                    WHEN ISNULL(v.Litres, 0) > 0 OR t.tt LIKE N'%FUEL%' OR t.tt LIKE N'%PETROL%'
                      OR a.UidUp LIKE N'%-FUEL'                                       THEN N'FUEL'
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

/* =====================================================================================
   2. FORM LOOKUP VIEW - point the form's Fuel / Oil / Toll lookups here
      (reads the cache, so it is fast and uses the same category as the card)
   ===================================================================================== */
CREATE OR ALTER VIEW dbo.FP_vw_003_FormLines
AS
SELECT
    [UID]              = c.LineUID,
    AccountNumber      = c.AccountNumberRaw,
    StatementDate      = c.StatementDateRaw,
    Category           = c.Category,                                   -- FUEL / OIL / TOLL / BANK
    TxDate             = CASE WHEN c.TxnDate IS NULL THEN N''
                              ELSE CONVERT(NVARCHAR(2), DAY(c.TxnDate)) + N' ' + DATENAME(MONTH, c.TxnDate) END,   -- "28 October"
    TxDay              = c.TxnDay,
    Location           = c.Location,
    Amount             = c.Amount,
    Litres             = c.Litres,
    Mileage            = c.Mileage,
    Private            = CAST(c.PrivateFlag AS INT),
    PrivateAmount      = c.PrivateAmount,
    TxnDateSort        = c.TxnDate
FROM dbo.FP_LineCache AS c;
GO

/* rebuild the cache with the new rule */
EXEC dbo.FP_usp_000_RefreshCache;
PRINT N'FP_07: parse view altered, FP_vw_003_FormLines created, cache rebuilt.';
GO

/* =====================================================================================
   3. CHECKS
   ===================================================================================== */

/* 3.1 DN51HBGP - all three November lines must now be FUEL */
SELECT LineUID, StatementMonth, TxnDate, TxnDay, FuelType, Litres, Category, Amount
FROM dbo.FP_LineCache
WHERE LineAccKey = N'DN51HBGP'
ORDER BY StatementMonth, TxnDate;

/* 3.2 every line where the import's UID suffix disagrees with the real category */
SELECT LineUID, CardHolder, StatementDateRaw, Location, TransactionType, FuelType, Litres, Amount,
       UidSuffix = RIGHT(LineUID, CHARINDEX(N'-', REVERSE(LineUID) + N'-') - 1),
       RealCategory = Category
FROM dbo.FP_LineCache
WHERE UPPER(RIGHT(LineUID, CHARINDEX(N'-', REVERSE(LineUID) + N'-') - 1)) IN (N'FUEL', N'OIL', N'TOLL')
  AND UPPER(RIGHT(LineUID, CHARINDEX(N'-', REVERSE(LineUID) + N'-') - 1)) <> Category
ORDER BY StatementMonth DESC, CardHolder;

/* 3.3 where the UID suffix is built (import proc / function / trigger in THIS database).
       If nothing is listed, the UID is built in the Laserfiche Workflow that imports
       the statement - look for the step that sets the -OIL ending. */
SELECT ObjectName = OBJECT_NAME(m.object_id), o.type_desc
FROM sys.sql_modules AS m
JOIN sys.objects AS o ON o.object_id = m.object_id
WHERE (m.definition LIKE N'%''-OIL''%' OR m.definition LIKE N'%-OIL%' OR m.definition LIKE N'%''OIL''%')
  AND OBJECT_NAME(m.object_id) NOT LIKE N'FP[_]vw[_]000%'
  AND OBJECT_NAME(m.object_id) NOT LIKE N'FP[_]vw[_]003%'
ORDER BY ObjectName;
GO
