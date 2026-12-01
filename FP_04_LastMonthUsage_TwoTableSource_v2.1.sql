/* =====================================================================================
   FP - FNB Petrol Statement  |  FP_04  v2.1  (private expenses)
   "Last month" lookup rebuilt so that ALL data comes from the two main tables:
       dbo.Petrol_Statements   (header : one row per account per statement)
       dbo.[Petrol Details]    (lines  : fuel / oil / toll / bank charge transactions)
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm  (the database that holds both tables) - run the WHOLE file
   SAFE TO RE-RUN : yes (CREATE OR ALTER everywhere, no data is changed)

   OBJECTS (re)built
     Functions  dbo.FP_fn_003_ParseDate      text/Excel-serial -> DATE (language independent for "October 2026")
                dbo.FP_fn_001_ParseMonth     same signature as before -> first day of month
                dbo.FP_fn_002_AccountKey     account number match key (no spaces / dashes / leading zeros)
                dbo.FP_fn_004_NameKey        name match key (upper case, single spaces)
                dbo.FP_fn_005_ToMoney        text amount -> DECIMAL(18,2)  ("R 1 234,50", "(12.00)" etc.)
     Views      dbo.FP_vw_000_Statements     Petrol_Statements, cleaned
                dbo.FP_vw_000_PetrolLines    [Petrol Details], cleaned + matched to its statement header
                dbo.FP_vw_002_StatementMonthly  one row per account per month (header + lines)
                dbo.FP_vw_001_ClaimMonthly      one row per account per month (processed / claimed lines only)
     Proc       dbo.FP_usp_001_LastMonthUsage   same inputs, same LM_* columns (+ 6 new columns at the end)

   v2.1 PRIVATE EXPENSES
     - Adds 2 columns to dbo.[Petrol Details] (only if missing, existing rows untouched):
           [Private]         BIT NOT NULL DEFAULT 0   1 = whole line is private
           [Private Amount]  DECIMAL(18,2) NULL       part-private: the private portion of the line
       Private amount per line = [Private Amount] if filled, else Amount if [Private] = 1, else 0.
     - New proc dbo.FP_usp_002_SetLinePrivate  (Laserfiche Workflow writes the form's Private toggle back)
     - PrivateTotal (+ per FUEL/OIL/TOLL split) and BusinessTotal in FP_vw_001 / FP_vw_002
     - LM_Private is now filled; new LM_PrivateCount and LM_Business at the end of the proc output.

   NOTES
     - Old column names in FP_vw_001 / FP_vw_002 are kept, so existing lookups keep working.
     - MissingReceiptTotal: no column for this in the two tables, so LM_Missing = ''.
     - Section 5 lists every FP_/FPD_ object that still reads from any OTHER table.
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
GO

/* =====================================================================================
   0. PRE-CHECK - both main tables must exist in THIS database
   ===================================================================================== */
IF OBJECT_ID(N'dbo.Petrol_Statements', N'U') IS NULL OR OBJECT_ID(N'dbo.[Petrol Details]', N'U') IS NULL
BEGIN
    RAISERROR(N'FP_04: dbo.Petrol_Statements and/or dbo.[Petrol Details] not found in this database. Connect to az-san-data-ecm and run again. Script stopped.', 16, 1) WITH NOWAIT;
    SET NOEXEC ON;
END
ELSE
    PRINT N'FP_04: both main tables found in ' + DB_NAME();
GO

/* =====================================================================================
   0b. PRIVATE EXPENSE COLUMNS on dbo.[Petrol Details]  (added once, safe to re-run)
   ===================================================================================== */
IF COL_LENGTH(N'dbo.[Petrol Details]', N'Private') IS NULL
BEGIN
    ALTER TABLE dbo.[Petrol Details]
        ADD [Private] BIT NOT NULL CONSTRAINT DF_PetrolDetails_Private DEFAULT (0);
    PRINT N'FP_04: column [Private] added to dbo.[Petrol Details]';
END
ELSE PRINT N'FP_04: column [Private] already exists';

IF COL_LENGTH(N'dbo.[Petrol Details]', N'Private Amount') IS NULL
BEGIN
    ALTER TABLE dbo.[Petrol Details] ADD [Private Amount] DECIMAL(18,2) NULL;
    PRINT N'FP_04: column [Private Amount] added to dbo.[Petrol Details]';
END
ELSE PRINT N'FP_04: column [Private Amount] already exists';
GO

/* =====================================================================================
   1. HELPER FUNCTIONS
   ===================================================================================== */

/* 1.1 Text -> DATE. Handles: 2026-10-15, 2026-10-15 08:30, 2026/10/15, 15/10/2026, 15-10-2026,
       20261015, Excel serial (46288), "October 2026", "Oct 2026", "Oct-2026", and other formats
       SQL Server understands. Month-name parsing does NOT depend on the login language. */
CREATE OR ALTER FUNCTION dbo.FP_fn_003_ParseDate (@s NVARCHAR(50))
RETURNS DATE
AS
BEGIN
    DECLARE @x NVARCHAR(50) = LTRIM(RTRIM(REPLACE(ISNULL(@s, N''), NCHAR(160), N' ')));
    IF @x = N'' RETURN NULL;

    DECLARE @d DATE = COALESCE(
        TRY_CONVERT(DATE, LEFT(@x, 10), 23),     -- yyyy-mm-dd (also yyyy-mm-ddThh:mm)
        TRY_CONVERT(DATE, LEFT(@x, 10), 111),    -- yyyy/mm/dd
        TRY_CONVERT(DATE, LEFT(@x, 10), 103),    -- dd/mm/yyyy
        TRY_CONVERT(DATE, LEFT(@x, 10), 105));   -- dd-mm-yyyy

    /* Excel serial date, e.g. 46288 */
    IF @d IS NULL AND LEN(@x) = 5 AND @x NOT LIKE N'%[^0-9]%'
        SET @d = DATEADD(DAY, CAST(@x AS INT), CAST('1899-12-30' AS DATE));

    /* yyyymmdd */
    IF @d IS NULL AND LEN(@x) = 8 AND @x NOT LIKE N'%[^0-9]%'
        SET @d = TRY_CONVERT(DATE, @x, 112);

    /* "October 2026" / "Oct 2026" / "Oct-2026" (exactly month + year) */
    IF @d IS NULL AND @x LIKE N'[A-Za-z]%' AND @x LIKE N'%[12][0-9][0-9][0-9]'
    BEGIN
        DECLARE @p INT = CHARINDEX(UPPER(LEFT(@x, 3)), N'JANFEBMARAPRMAYJUNJULAUGSEPOCTNOVDEC');
        DECLARE @y INT = TRY_CONVERT(INT, RIGHT(@x, 4));
        DECLARE @rest NVARCHAR(50) = LTRIM(RTRIM(REPLACE(SUBSTRING(@x, CHARINDEX(N' ', @x + N' '), 50), N'-', N' ')));
        IF @p > 0 AND (@p - 1) % 3 = 0 AND @y BETWEEN 1990 AND 2100
           AND (@rest = N'' OR CHARINDEX(N' ', @rest) = 0)
            SET @d = DATEFROMPARTS(@y, (@p + 2) / 3, 1);
    END

    /* anything else SQL Server can read */
    IF @d IS NULL
        SET @d = COALESCE(TRY_CONVERT(DATE, @x), TRY_CONVERT(DATE, N'1 ' + @x));

    RETURN @d;
END
GO

/* 1.2 Same name and signature as before - returns the first day of the month */
CREATE OR ALTER FUNCTION dbo.FP_fn_001_ParseMonth (@s NVARCHAR(50))
RETURNS DATE
AS
BEGIN
    DECLARE @d DATE = dbo.FP_fn_003_ParseDate(@s);
    RETURN CASE WHEN @d IS NULL THEN NULL ELSE DATEFROMPARTS(YEAR(@d), MONTH(@d), 1) END;
END
GO

/* 1.3 Account number match key: "0012-3456 789" -> "123456789" */
CREATE OR ALTER FUNCTION dbo.FP_fn_002_AccountKey (@s NVARCHAR(100))
RETURNS NVARCHAR(50)
AS
BEGIN
    DECLARE @x NVARCHAR(100) = UPPER(LTRIM(RTRIM(ISNULL(@s, N''))));
    SET @x = REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(@x, N' ', N''), N'-', N''), NCHAR(160), N''), N'.', N''), N'/', N'');
    SET @x = SUBSTRING(@x, PATINDEX(N'%[^0]%', @x + N'.'), 100);   -- strip leading zeros
    RETURN LEFT(@x, 50);
END
GO

/* 1.4 Name match key: "  august   frauenstein " -> "AUGUST FRAUENSTEIN" */
CREATE OR ALTER FUNCTION dbo.FP_fn_004_NameKey (@s NVARCHAR(200))
RETURNS NVARCHAR(200)
AS
BEGIN
    DECLARE @x NVARCHAR(200) = UPPER(LTRIM(RTRIM(REPLACE(ISNULL(@s, N''), NCHAR(160), N' '))));
    SET @x = REPLACE(REPLACE(REPLACE(REPLACE(@x, N'    ', N' '), N'   ', N' '), N'  ', N' '), N'  ', N' ');
    RETURN @x;
END
GO

/* 1.5 Text amount -> DECIMAL(18,2). "R 1 234.50" / "1,234.50" / "123,45" / "(12.00)" */
CREATE OR ALTER FUNCTION dbo.FP_fn_005_ToMoney (@s NVARCHAR(100))
RETURNS DECIMAL(18,2)
AS
BEGIN
    DECLARE @x NVARCHAR(100) = UPPER(LTRIM(RTRIM(ISNULL(@s, N''))));
    IF @x = N'' RETURN NULL;
    SET @x = REPLACE(REPLACE(REPLACE(@x, N'R', N''), N' ', N''), NCHAR(160), N'');

    DECLARE @neg BIT = 0;
    IF @x LIKE N'(%)'
    BEGIN
        SET @neg = 1;
        SET @x = REPLACE(REPLACE(@x, N'(', N''), N')', N'');
    END

    SET @x = CASE WHEN CHARINDEX(N'.', @x) > 0 THEN REPLACE(@x, N',', N'')    -- 1,234.50
                  ELSE REPLACE(@x, N',', N'.') END;                          -- 123,45

    DECLARE @v DECIMAL(18,2) = COALESCE(TRY_CONVERT(DECIMAL(18,2), @x),
                                        TRY_CONVERT(DECIMAL(18,2), TRY_CONVERT(FLOAT, @x)));
    RETURN CASE WHEN @neg = 1 THEN -@v ELSE @v END;
END
GO

/* =====================================================================================
   2. BASE VIEWS - the only objects that read the two main tables
   ===================================================================================== */

/* 2.1 Statement headers (dbo.Petrol_Statements) */
CREATE OR ALTER VIEW dbo.FP_vw_000_Statements
AS
SELECT
    StatementId      = s.StatementId,
    AccountHolder    = LTRIM(RTRIM(ISNULL(s.AccountHolder, N''))),
    HolderKey        = dbo.FP_fn_004_NameKey(s.AccountHolder),
    AccountNumber    = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), s.AccountNumber), N''))),
    AccountKey       = dbo.FP_fn_002_AccountKey(CONVERT(NVARCHAR(100), s.AccountNumber)),
    StatementDateRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), s.StatementDate), N''))),
    StatementDate    = dbo.FP_fn_003_ParseDate(CONVERT(NVARCHAR(50), s.StatementDate)),
    StatementMonth   = dbo.FP_fn_001_ParseMonth(CONVERT(NVARCHAR(50), s.StatementDate)),
    StatementValue   = CAST(ISNULL(s.StatementValue, 0) AS DECIMAL(18,2)),
    SQLValue         = CAST(ISNULL(s.SQLValue, 0)       AS DECIMAL(18,2)),
    BankCharges      = CAST(ISNULL(s.BankCharges, 0)    AS DECIMAL(18,2))
FROM dbo.Petrol_Statements AS s;
GO

/* 2.2 Transaction lines (dbo.[Petrol Details]) matched to their statement header
       Match: same statement month AND (same account key  OR  - when the line has no
       account number - card holder name = AccountHolder). */
CREATE OR ALTER VIEW dbo.FP_vw_000_PetrolLines
AS
SELECT
    LineUID          = d.[UID],
    CardHolder       = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Name]), N''))),
    AccountNumber    = COALESCE(NULLIF(a.AccRaw, N''), h.AccountNumber, N''),
    AccountKey       = COALESCE(NULLIF(a.AccKey, N''), h.AccountKey, N''),
    StatementId      = h.StatementId,
    AccountHolder    = COALESCE(h.AccountHolder, LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Name]), N'')))),
    StatementDateRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Statement Date]), N''))),
    HeaderStatementDate = ISNULL(h.StatementDateRaw, N''),
    StatementMonth   = m.StatementMonth,
    TxnDate          = td.TxnDate,
    TxnDay           = ISNULL(DATENAME(WEEKDAY, td.TxnDate), LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Date of Transaction]), N'')))),
    Location         = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))),
    TransactionType  = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N''))),
    FuelType         = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N''))),
    SortValue        = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N''))),
    Category         = c.Category,
    Amount           = ISNULL(v.Amount, 0),
    VAT              = ISNULL(v.VAT, 0),
    BankChargeLine   = ISNULL(v.BankCharge, 0),
    Litres           = ISNULL(v.Litres, 0),
    Mileage          = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Mileage]), N''))),
    ProcessedRaw     = f.P,
    ClaimRaw         = f.C,
    IsClaimed        = CASE WHEN f.PYes = 1 OR f.CYes = 1 OR f.CRef <> N'' THEN 1 ELSE 0 END,
    ClaimRef         = f.CRef,
    PrivateFlag      = pv.PFlag,
    PrivateAmount    = pv.PAmt,
    BusinessAmount   = ISNULL(v.Amount, 0) - pv.PAmt,
    IsPrivate        = CASE WHEN pv.PAmt <> 0 THEN 1 ELSE 0 END,
    MatchType        = CASE WHEN h.StatementId IS NULL THEN N'None'
                            WHEN a.AccKey <> N''     THEN N'Account'
                            ELSE N'Name' END
FROM dbo.[Petrol Details] AS d
CROSS APPLY (SELECT AccRaw = LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(50), d.[Account Number]), N''))),
                    AccKey = dbo.FP_fn_002_AccountKey(CONVERT(NVARCHAR(100), d.[Account Number])),
                    NameKey = dbo.FP_fn_004_NameKey(CONVERT(NVARCHAR(200), d.[Name]))) AS a
CROSS APPLY (SELECT TxnDate = dbo.FP_fn_003_ParseDate(CONVERT(NVARCHAR(50), d.[Date]))) AS td
CROSS APPLY (SELECT StatementMonth = COALESCE(dbo.FP_fn_001_ParseMonth(CONVERT(NVARCHAR(50), d.[Statement Date])),
                                              DATEFROMPARTS(YEAR(td.TxnDate), MONTH(td.TxnDate), 1))) AS m
OUTER APPLY (SELECT TOP (1) s.StatementId, s.AccountHolder, s.AccountNumber, s.AccountKey, s.StatementDateRaw
             FROM dbo.FP_vw_000_Statements AS s
             WHERE s.StatementMonth = m.StatementMonth
               AND (   (a.AccKey <> N'' AND s.AccountKey = a.AccKey)
                    OR (a.AccKey =  N'' AND a.NameKey <> N'' AND s.HolderKey = a.NameKey))
             ORDER BY s.StatementId DESC) AS h
CROSS APPLY (SELECT Amount     = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Amount]),       dbo.FP_fn_005_ToMoney(CONVERT(NVARCHAR(100), d.[Amount]))),
                    VAT        = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[VAT]),          dbo.FP_fn_005_ToMoney(CONVERT(NVARCHAR(100), d.[VAT]))),
                    BankCharge = COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Bank Charges]), dbo.FP_fn_005_ToMoney(CONVERT(NVARCHAR(100), d.[Bank Charges]))),
                    Litres     = COALESCE(TRY_CONVERT(DECIMAL(18,3), d.[Litres]),       dbo.FP_fn_005_ToMoney(CONVERT(NVARCHAR(100), d.[Litres])))) AS v
CROSS APPLY (SELECT so = UPPER(LTRIM(RTRIM(ISNULL(CONVERT(NVARCHAR(100), d.[Sort]), N'')))),
                    tt = UPPER(ISNULL(CONVERT(NVARCHAR(200), d.[Transaction Type]), N'') + N'|' + ISNULL(CONVERT(NVARCHAR(100), d.[Fuel Type]), N'')),
                    lo = UPPER(ISNULL(CONVERT(NVARCHAR(400), d.[Location]), N''))) AS t
CROSS APPLY (SELECT Category = CASE
                    /* 1) explicit group in [Sort] (set by the import procedure) */
                    WHEN t.so IN (N'FUEL', N'PETROL', N'DIESEL')                    THEN N'FUEL'
                    WHEN t.so IN (N'OIL', N'OILS', N'LUBRICANTS')                   THEN N'OIL'
                    WHEN t.so IN (N'TOLL', N'TOLLS', N'TOLLGATE', N'TOLL GATE')     THEN N'TOLL'
                    WHEN t.so LIKE N'%BANK%' OR t.so LIKE N'%CHARGE%'               THEN N'BANK'
                    /* 2) fall back to Transaction Type / Fuel Type / Location text */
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
/* Private: [Private Amount] when filled (part-private), else the full Amount when [Private] = 1 */
CROSS APPLY (SELECT PFlag = CASE WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN 1 ELSE 0 END,
                    PAmt  = CAST(CASE WHEN d.[Private Amount] IS NOT NULL THEN d.[Private Amount]
                                      WHEN TRY_CONVERT(INT, d.[Private]) = 1 THEN ISNULL(v.Amount, 0)
                                      ELSE 0 END AS DECIMAL(18,2))) AS pv;
GO

/* =====================================================================================
   3. MONTHLY VIEWS (same names and column names as before + extra columns)
   ===================================================================================== */

/* 3.1 One row per account per month - statement header + ALL lines
       GrandTotal = Petrol + Oil + Toll from the lines.
       If a month has a header but no lines yet, GrandTotal = StatementValue (TotalSource = 'Header'). */
CREATE OR ALTER VIEW dbo.FP_vw_002_StatementMonthly
AS
WITH L AS
(
    SELECT
        AccountKey, StatementMonth,
        AccountNumber   = MAX(AccountNumber),
        CardHolder      = MAX(CardHolder),
        LineStatementDate = MAX(StatementDateRaw),
        PetrolTotal     = SUM(CASE WHEN Category = N'FUEL'  THEN Amount ELSE 0 END),
        OilTotal        = SUM(CASE WHEN Category = N'OIL'   THEN Amount ELSE 0 END),
        TollTotal       = SUM(CASE WHEN Category = N'TOLL'  THEN Amount ELSE 0 END),
        OtherTotal      = SUM(CASE WHEN Category = N'OTHER' THEN Amount ELSE 0 END),
        PrivateTotal    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN PrivateAmount ELSE 0 END),
        PrivatePetrol   = SUM(CASE WHEN Category = N'FUEL' THEN PrivateAmount ELSE 0 END),
        PrivateOil      = SUM(CASE WHEN Category = N'OIL'  THEN PrivateAmount ELSE 0 END),
        PrivateToll     = SUM(CASE WHEN Category = N'TOLL' THEN PrivateAmount ELSE 0 END),
        PrivateCount    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN IsPrivate ELSE 0 END),
        BankLineTotal   = SUM(CASE WHEN Category = N'BANK'  THEN Amount ELSE 0 END) + SUM(BankChargeLine),
        VATTotal        = SUM(VAT),
        Litres          = SUM(Litres),
        FuelCount       = SUM(CASE WHEN Category = N'FUEL' THEN 1 ELSE 0 END),
        OilCount        = SUM(CASE WHEN Category = N'OIL'  THEN 1 ELSE 0 END),
        TollCount       = SUM(CASE WHEN Category = N'TOLL' THEN 1 ELSE 0 END),
        LineCount       = COUNT(*),
        ClaimedLines    = SUM(IsClaimed)
    FROM dbo.FP_vw_000_PetrolLines
    WHERE AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
),
H AS
(
    SELECT
        AccountKey, StatementMonth,
        StatementId     = MAX(StatementId),
        AccountHolder   = MAX(AccountHolder),
        AccountNumber   = MAX(AccountNumber),
        StatementDate   = MAX(StatementDateRaw),
        StatementValue  = SUM(StatementValue),
        SQLValue        = SUM(SQLValue),
        BankCharges     = SUM(BankCharges),
        HeaderCount     = COUNT(*)
    FROM dbo.FP_vw_000_Statements
    WHERE AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
)
SELECT
    AccountKey        = COALESCE(h.AccountKey, l.AccountKey),
    AccountNumber     = COALESCE(NULLIF(h.AccountNumber, N''), l.AccountNumber),
    AccountHolder     = COALESCE(NULLIF(h.AccountHolder, N''), l.CardHolder, N''),
    StatementId       = h.StatementId,
    StatementMonth    = COALESCE(h.StatementMonth, l.StatementMonth),
    StatementDate     = COALESCE(NULLIF(h.StatementDate, N''), l.LineStatementDate, N''),
    PetrolTotal       = CAST(ISNULL(l.PetrolTotal, 0) AS DECIMAL(18,2)),
    OilTotal          = CAST(ISNULL(l.OilTotal, 0)    AS DECIMAL(18,2)),
    TollTotal         = CAST(ISNULL(l.TollTotal, 0)   AS DECIMAL(18,2)),
    OtherTotal        = CAST(ISNULL(l.OtherTotal, 0)  AS DECIMAL(18,2)),
    GrandTotal        = CAST(CASE WHEN ISNULL(l.LineCount, 0) > 0
                                  THEN l.PetrolTotal + l.OilTotal + l.TollTotal
                                  ELSE ISNULL(h.StatementValue, 0) END AS DECIMAL(18,2)),
    TotalSource       = CASE WHEN ISNULL(l.LineCount, 0) > 0 THEN N'Lines' ELSE N'Header' END,
    PrivateTotal      = CAST(ISNULL(l.PrivateTotal, 0)  AS DECIMAL(18,2)),
    PrivatePetrol     = CAST(ISNULL(l.PrivatePetrol, 0) AS DECIMAL(18,2)),
    PrivateOil        = CAST(ISNULL(l.PrivateOil, 0)    AS DECIMAL(18,2)),
    PrivateToll       = CAST(ISNULL(l.PrivateToll, 0)   AS DECIMAL(18,2)),
    PrivateCount      = ISNULL(l.PrivateCount, 0),
    BusinessTotal     = CAST(CASE WHEN ISNULL(l.LineCount, 0) > 0
                                  THEN l.PetrolTotal + l.OilTotal + l.TollTotal - l.PrivateTotal
                                  ELSE ISNULL(h.StatementValue, 0) END AS DECIMAL(18,2)),
    BankChargeTotal   = CAST(CASE WHEN ISNULL(h.BankCharges, 0) <> 0 THEN h.BankCharges
                                  ELSE ISNULL(l.BankLineTotal, 0) END AS DECIMAL(18,2)),
    VATTotal          = CAST(ISNULL(l.VATTotal, 0) AS DECIMAL(18,2)),
    Litres            = CAST(ISNULL(l.Litres, 0)   AS DECIMAL(18,3)),
    StatementValue    = CAST(ISNULL(h.StatementValue, 0) AS DECIMAL(18,2)),
    SQLValue          = CAST(ISNULL(h.SQLValue, 0)       AS DECIMAL(18,2)),
    LineTotal         = CAST(ISNULL(l.PetrolTotal + l.OilTotal + l.TollTotal + l.OtherTotal, 0) AS DECIMAL(18,2)),
    FuelCount         = ISNULL(l.FuelCount, 0),
    OilCount          = ISNULL(l.OilCount, 0),
    TollCount         = ISNULL(l.TollCount, 0),
    LineCount         = ISNULL(l.LineCount, 0),
    ClaimedLines      = ISNULL(l.ClaimedLines, 0),
    HasHeader         = CASE WHEN h.AccountKey IS NULL THEN 0 ELSE 1 END,
    HeaderCount       = ISNULL(h.HeaderCount, 0)
FROM H AS h
FULL OUTER JOIN L AS l
       ON l.AccountKey = h.AccountKey
      AND l.StatementMonth = h.StatementMonth;
GO

/* 3.2 One row per account per month - CLAIMED / PROCESSED lines only
       (a line counts when [Processed] = Yes/1/True..., or [Claim] = Yes, or [Claim] holds a reference) */
CREATE OR ALTER VIEW dbo.FP_vw_001_ClaimMonthly
AS
WITH C AS
(
    SELECT
        AccountKey, StatementMonth,
        ClaimRef        = MAX(NULLIF(ClaimRef, N'')),
        PetrolTotal     = SUM(CASE WHEN Category = N'FUEL'  THEN Amount ELSE 0 END),
        OilTotal        = SUM(CASE WHEN Category = N'OIL'   THEN Amount ELSE 0 END),
        TollTotal       = SUM(CASE WHEN Category = N'TOLL'  THEN Amount ELSE 0 END),
        OtherTotal      = SUM(CASE WHEN Category = N'OTHER' THEN Amount ELSE 0 END),
        PrivateTotal    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN PrivateAmount ELSE 0 END),
        PrivatePetrol   = SUM(CASE WHEN Category = N'FUEL' THEN PrivateAmount ELSE 0 END),
        PrivateOil      = SUM(CASE WHEN Category = N'OIL'  THEN PrivateAmount ELSE 0 END),
        PrivateToll     = SUM(CASE WHEN Category = N'TOLL' THEN PrivateAmount ELSE 0 END),
        PrivateCount    = SUM(CASE WHEN Category IN (N'FUEL', N'OIL', N'TOLL') THEN IsPrivate ELSE 0 END),
        FuelCount       = SUM(CASE WHEN Category = N'FUEL' THEN 1 ELSE 0 END),
        OilCount        = SUM(CASE WHEN Category = N'OIL'  THEN 1 ELSE 0 END),
        TollCount       = SUM(CASE WHEN Category = N'TOLL' THEN 1 ELSE 0 END),
        ClaimedLines    = COUNT(*)
    FROM dbo.FP_vw_000_PetrolLines
    WHERE IsClaimed = 1 AND AccountKey <> N'' AND StatementMonth IS NOT NULL
    GROUP BY AccountKey, StatementMonth
)
SELECT
    AccountKey          = c.AccountKey,
    AccountNumber       = ISNULL(s.AccountNumber, N''),
    AccountHolder       = ISNULL(s.AccountHolder, N''),
    StatementId         = s.StatementId,
    StatementMonth      = c.StatementMonth,
    StatementDate       = ISNULL(s.StatementDate, N''),
    ClaimRef            = c.ClaimRef,
    PetrolTotal         = CAST(c.PetrolTotal AS DECIMAL(18,2)),
    OilTotal            = CAST(c.OilTotal    AS DECIMAL(18,2)),
    TollTotal           = CAST(c.TollTotal   AS DECIMAL(18,2)),
    OtherTotal          = CAST(c.OtherTotal  AS DECIMAL(18,2)),
    GrandTotal          = CAST(c.PetrolTotal + c.OilTotal + c.TollTotal AS DECIMAL(18,2)),
    PrivateTotal        = CAST(c.PrivateTotal  AS DECIMAL(18,2)),
    PrivatePetrol       = CAST(c.PrivatePetrol AS DECIMAL(18,2)),
    PrivateOil          = CAST(c.PrivateOil    AS DECIMAL(18,2)),
    PrivateToll         = CAST(c.PrivateToll   AS DECIMAL(18,2)),
    PrivateCount        = c.PrivateCount,
    BusinessTotal       = CAST(c.PetrolTotal + c.OilTotal + c.TollTotal - c.PrivateTotal AS DECIMAL(18,2)),
    MissingReceiptTotal = CAST(NULL AS DECIMAL(18,2)),     -- no source column in the two main tables
    FuelCount           = c.FuelCount,
    OilCount            = c.OilCount,
    TollCount           = c.TollCount,
    ClaimedLines        = c.ClaimedLines,
    TotalLines          = ISNULL(s.LineCount, c.ClaimedLines),
    ClaimComplete       = CASE WHEN c.ClaimedLines >= ISNULL(s.LineCount, 0) THEN N'Yes' ELSE N'No' END,
    StatementValue      = ISNULL(s.StatementValue, 0),
    BankChargeTotal     = ISNULL(s.BankChargeTotal, 0)
FROM C AS c
LEFT JOIN dbo.FP_vw_002_StatementMonthly AS s
       ON s.AccountKey = c.AccountKey
      AND s.StatementMonth = c.StatementMonth;
GO

/* =====================================================================================
   4. STORED PROCEDURE
   ===================================================================================== */

/* 4.1 LOOKUP - "Last month" card. Always returns exactly ONE row.
   Order of preference:
     1) Claimed/processed lines for the month BEFORE the current statement   (Source = Claim)
     2) All lines / header for that month                                    (Source = Statement)
     3) Most recent earlier claim / statement if the exact month is missing  (Source = ... (latest))
     4) Nothing found                                                        (Source = None)
   Data source: dbo.Petrol_Statements + dbo.[Petrol Details] only (via FP_vw_001 / FP_vw_002).
   Account numbers are matched on the clean key, so spaces / dashes / leading zeros don't matter.
   3-month average (before current month) is returned for the trend chip. */
CREATE OR ALTER PROCEDURE dbo.FP_usp_001_LastMonthUsage
    @AccountNumber NVARCHAR(50),
    @StatementDate NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @key  NVARCHAR(50) = dbo.FP_fn_002_AccountKey(@AccountNumber);
    DECLARE @cur  DATE = dbo.FP_fn_001_ParseMonth(@StatementDate);
    IF @cur IS NULL
        SET @cur = DATEFROMPARTS(YEAR(DATEADD(HOUR, 2, SYSUTCDATETIME())), MONTH(DATEADD(HOUR, 2, SYSUTCDATETIME())), 1);
    DECLARE @prev DATE = DATEADD(MONTH, -1, @cur);

    DECLARE @r TABLE
    (
        Src NVARCHAR(30), StatementMonth DATE, StatementDate NVARCHAR(50), ClaimRef NVARCHAR(50),
        PetrolTotal DECIMAL(18,2), OilTotal DECIMAL(18,2), TollTotal DECIMAL(18,2), GrandTotal DECIMAL(18,2),
        PrivateTotal DECIMAL(18,2), MissingReceiptTotal DECIMAL(18,2),
        FuelCount INT, OilCount INT, TollCount INT,
        StatementId INT, AccountHolder NVARCHAR(200), StatementValue DECIMAL(18,2),
        BankCharges DECIMAL(18,2), SQLValue DECIMAL(18,2), LineCount INT,
        PrivateCount INT, BusinessTotal DECIMAL(18,2)
    );

    IF @key <> N''
    BEGIN
        /* 1) claim for exact previous month */
        INSERT @r
        SELECT TOP (1) N'Claim', c.StatementMonth, c.StatementDate, c.ClaimRef,
               c.PetrolTotal, c.OilTotal, c.TollTotal, c.GrandTotal,
               c.PrivateTotal, c.MissingReceiptTotal, c.FuelCount, c.OilCount, c.TollCount,
               s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
               c.PrivateCount, c.BusinessTotal
        FROM dbo.FP_vw_001_ClaimMonthly AS c
        LEFT JOIN dbo.FP_vw_002_StatementMonthly AS s
               ON s.AccountKey = c.AccountKey AND s.StatementMonth = c.StatementMonth
        WHERE c.AccountKey = @key AND c.StatementMonth = @prev;

        /* 2) statement (all lines / header) for exact previous month */
        IF NOT EXISTS (SELECT 1 FROM @r)
            INSERT @r
            SELECT TOP (1) N'Statement', s.StatementMonth, s.StatementDate, NULL,
                   s.PetrolTotal, s.OilTotal, s.TollTotal, s.GrandTotal,
                   s.PrivateTotal, NULL, s.FuelCount, s.OilCount, s.TollCount,
                   s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
                   s.PrivateCount, s.BusinessTotal
            FROM dbo.FP_vw_002_StatementMonthly AS s
            WHERE s.AccountKey = @key AND s.StatementMonth = @prev;

        /* 3) latest earlier month (claim first, then statement) */
        IF NOT EXISTS (SELECT 1 FROM @r)
            INSERT @r
            SELECT TOP (1) N'Claim (latest)', c.StatementMonth, c.StatementDate, c.ClaimRef,
                   c.PetrolTotal, c.OilTotal, c.TollTotal, c.GrandTotal,
                   c.PrivateTotal, c.MissingReceiptTotal, c.FuelCount, c.OilCount, c.TollCount,
                   s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
                   c.PrivateCount, c.BusinessTotal
            FROM dbo.FP_vw_001_ClaimMonthly AS c
            LEFT JOIN dbo.FP_vw_002_StatementMonthly AS s
                   ON s.AccountKey = c.AccountKey AND s.StatementMonth = c.StatementMonth
            WHERE c.AccountKey = @key AND c.StatementMonth < @cur
            ORDER BY c.StatementMonth DESC;

        IF NOT EXISTS (SELECT 1 FROM @r)
            INSERT @r
            SELECT TOP (1) N'Statement (latest)', s.StatementMonth, s.StatementDate, NULL,
                   s.PetrolTotal, s.OilTotal, s.TollTotal, s.GrandTotal,
                   s.PrivateTotal, NULL, s.FuelCount, s.OilCount, s.TollCount,
                   s.StatementId, s.AccountHolder, s.StatementValue, s.BankChargeTotal, s.SQLValue, s.LineCount,
                   s.PrivateCount, s.BusinessTotal
            FROM dbo.FP_vw_002_StatementMonthly AS s
            WHERE s.AccountKey = @key AND s.StatementMonth < @cur
            ORDER BY s.StatementMonth DESC;
    END

    /* 3-month average (claim total preferred per month, else statement total) */
    DECLARE @avg3 DECIMAL(18,2);
    SELECT @avg3 = CAST(AVG(COALESCE(c.GrandTotal, s.GrandTotal)) AS DECIMAL(18,2))
    FROM dbo.FP_vw_002_StatementMonthly AS s
    LEFT JOIN dbo.FP_vw_001_ClaimMonthly AS c
           ON c.AccountKey = s.AccountKey AND c.StatementMonth = s.StatementMonth
    WHERE @key <> N''
      AND s.AccountKey = @key
      AND s.StatementMonth >= DATEADD(MONTH, -3, @cur)
      AND s.StatementMonth <  @cur;

    /* Output - text-safe for Forms (original 15 columns unchanged, 8 new columns at the end) */
    SELECT TOP (1)
        ISNULL(r.Src, N'None')                                                                            AS LM_Source,
        ISNULL(CONVERT(VARCHAR(10), r.StatementMonth, 23), '')                                            AS LM_Month,
        ISNULL(LEFT(DATENAME(MONTH, r.StatementMonth), 3) + ' ' + CAST(YEAR(r.StatementMonth) AS VARCHAR(4)), '') AS LM_Label,
        ISNULL(r.StatementDate, N'')                                                                      AS LM_StatementDate,
        ISNULL(r.ClaimRef, N'')                                                                           AS LM_ClaimRef,
        CAST(ISNULL(r.PetrolTotal, 0) AS DECIMAL(18,2))                                                   AS LM_Petrol,
        CAST(ISNULL(r.OilTotal, 0)    AS DECIMAL(18,2))                                                   AS LM_Oil,
        CAST(ISNULL(r.TollTotal, 0)   AS DECIMAL(18,2))                                                   AS LM_Toll,
        CAST(ISNULL(r.GrandTotal, 0)  AS DECIMAL(18,2))                                                   AS LM_Total,
        ISNULL(CAST(r.PrivateTotal AS VARCHAR(30)), '')                                                   AS LM_Private,
        ISNULL(CAST(r.MissingReceiptTotal AS VARCHAR(30)), '')                                            AS LM_Missing,
        ISNULL(r.FuelCount, 0)                                                                            AS LM_FuelCount,
        ISNULL(r.OilCount, 0)                                                                             AS LM_OilCount,
        ISNULL(r.TollCount, 0)                                                                            AS LM_TollCount,
        ISNULL(CAST(@avg3 AS VARCHAR(30)), '')                                                            AS LM_Avg3,
        /* new */
        ISNULL(CAST(r.StatementId AS VARCHAR(20)), '')                                                    AS LM_StatementId,
        ISNULL(r.AccountHolder, N'')                                                                      AS LM_AccountHolder,
        CAST(ISNULL(r.StatementValue, 0) AS DECIMAL(18,2))                                                AS LM_StatementValue,
        CAST(ISNULL(r.BankCharges, 0)    AS DECIMAL(18,2))                                                AS LM_BankCharges,
        CAST(ISNULL(r.SQLValue, 0)       AS DECIMAL(18,2))                                                AS LM_SQLValue,
        ISNULL(r.LineCount, 0)                                                                            AS LM_LineCount,
        ISNULL(r.PrivateCount, 0)                                                                         AS LM_PrivateCount,
        CAST(ISNULL(r.BusinessTotal, 0) AS DECIMAL(18,2))                                                 AS LM_Business
    FROM (SELECT 1 AS x) AS d
    LEFT JOIN @r AS r ON 1 = 1;
END
GO

/* 4.2 WORKFLOW WRITE-BACK - mark one [Petrol Details] line as private / business.
   Call once per form table row (Workflow: For Each Row -> Custom Query).
     @UID            the line's [UID] (carry it in a hidden column of the form table)
     @IsPrivate      1/Yes/True/Private = private, anything else = business
     @PrivateAmount  optional part-private amount. Blank/NULL = whole line when @IsPrivate = 1.
   Returns 1 row: Result (OK / NOT FOUND / NO UID / BAD AMOUNT), RowsUpdated, UID */
CREATE OR ALTER PROCEDURE dbo.FP_usp_002_SetLinePrivate
    @UID           NVARCHAR(100),
    @IsPrivate     NVARCHAR(20)  = N'0',
    @PrivateAmount NVARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @u   NVARCHAR(100) = LTRIM(RTRIM(ISNULL(@UID, N'')));
    DECLARE @p   BIT = CASE WHEN UPPER(LTRIM(RTRIM(ISNULL(@IsPrivate, N'')))) IN (N'1', N'Y', N'YES', N'TRUE', N'PRIVATE', N'ON') THEN 1 ELSE 0 END;
    DECLARE @amt DECIMAL(18,2) = dbo.FP_fn_005_ToMoney(@PrivateAmount);

    IF @u = N''
    BEGIN
        SELECT Result = N'NO UID', RowsUpdated = 0, [UID] = @u;
        RETURN;
    END

    IF NULLIF(LTRIM(RTRIM(ISNULL(@PrivateAmount, N''))), N'') IS NOT NULL AND @amt IS NULL
    BEGIN
        SELECT Result = N'BAD AMOUNT', RowsUpdated = 0, [UID] = @u;
        RETURN;
    END

    UPDATE d
    SET [Private]        = @p,
        [Private Amount] = CASE WHEN @p = 1 AND @amt IS NOT NULL
                                 AND ABS(@amt) < ABS(COALESCE(TRY_CONVERT(DECIMAL(18,2), d.[Amount]),
                                                              dbo.FP_fn_005_ToMoney(CONVERT(NVARCHAR(100), d.[Amount]))))
                                THEN @amt          -- part-private
                                ELSE NULL END      -- whole line (or business)
    FROM dbo.[Petrol Details] AS d
    WHERE LTRIM(RTRIM(CONVERT(NVARCHAR(100), d.[UID]))) = @u;

    DECLARE @n INT = @@ROWCOUNT;
    SELECT Result = CASE WHEN @n = 0 THEN N'NOT FOUND' ELSE N'OK' END, RowsUpdated = @n, [UID] = @u;
END
GO

PRINT N'FP_04: functions, views and FP_usp_001_LastMonthUsage rebuilt from Petrol_Statements + [Petrol Details].';
GO

/* =====================================================================================
   5. CHECKS - read each result grid
   ===================================================================================== */

/* 5.1 Row counts: DetailRows must = LineViewRows, StatementRows must = HeaderViewRows */
SELECT DetailRows     = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       LineViewRows   = (SELECT COUNT(*) FROM dbo.FP_vw_000_PetrolLines),
       StatementRows  = (SELECT COUNT(*) FROM dbo.Petrol_Statements),
       HeaderViewRows = (SELECT COUNT(*) FROM dbo.FP_vw_000_Statements);

/* 5.2 How lines matched their statement header (Account / Name / None) */
SELECT MatchType, Lines = COUNT(*) FROM dbo.FP_vw_000_PetrolLines GROUP BY MatchType ORDER BY MatchType;

/* 5.3 Lines that did NOT match a header, or have no account / month (should be empty or small) */
SELECT TOP (100) StatementDateRaw, AccountNumber, CardHolder, Lines = COUNT(*), Amount = SUM(Amount)
FROM dbo.FP_vw_000_PetrolLines
WHERE MatchType = N'None' OR AccountKey = N'' OR StatementMonth IS NULL
GROUP BY StatementDateRaw, AccountNumber, CardHolder
ORDER BY Lines DESC;

/* 5.4 Statement dates that could not be read (should be empty) */
SELECT Source = N'Petrol_Statements', RawValue = StatementDateRaw, RowCnt = COUNT(*)
FROM dbo.FP_vw_000_Statements WHERE StatementMonth IS NULL GROUP BY StatementDateRaw
UNION ALL
SELECT N'Petrol Details', StatementDateRaw, COUNT(*)
FROM dbo.FP_vw_000_PetrolLines WHERE StatementMonth IS NULL GROUP BY StatementDateRaw;

/* 5.5 Category split - check FUEL / OIL / TOLL / BANK. Anything in OTHER needs a rule in section 2.2 */
SELECT Category, SortValue, TransactionType, Lines = COUNT(*), Amount = SUM(Amount)
FROM dbo.FP_vw_000_PetrolLines
GROUP BY Category, SortValue, TransactionType
ORDER BY Category, Lines DESC;

/* 5.6b Private split per month (latest 50) - BusinessTotal + PrivateTotal must = GrandTotal */
SELECT TOP (50) AccountNumber, AccountHolder, StatementMonth,
       GrandTotal, PrivateTotal, BusinessTotal, PrivatePetrol, PrivateOil, PrivateToll, PrivateCount,
       CheckOK = CASE WHEN TotalSource = N'Header' OR BusinessTotal + PrivateTotal = GrandTotal THEN N'Yes' ELSE N'No' END
FROM dbo.FP_vw_002_StatementMonthly
ORDER BY StatementMonth DESC, AccountNumber;

/* 5.6c Private lines (should list what the forms marked as private) */
SELECT TOP (100) LineUID, CardHolder, AccountNumber, StatementMonth, TxnDate, Category, Amount,
       PrivateFlag, PrivateAmount, BusinessAmount
FROM dbo.FP_vw_000_PetrolLines
WHERE IsPrivate = 1
ORDER BY StatementMonth DESC, CardHolder;

/* 5.6 Claimed flag split - check that Processed / Claim are read the way you expect */
SELECT ProcessedRaw, ClaimRaw, IsClaimed, Lines = COUNT(*)
FROM dbo.FP_vw_000_PetrolLines
GROUP BY ProcessedRaw, ClaimRaw, IsClaimed
ORDER BY Lines DESC;

/* 5.7 Reconcile: lines vs StatementValue per account per month (latest 50) */
SELECT TOP (50) AccountNumber, AccountHolder, StatementMonth, StatementDate,
       LineTotal, BankChargeTotal, StatementValue, SQLValue,
       DiffToStatement = StatementValue - (LineTotal + BankChargeTotal),
       LineCount, HasHeader, TotalSource
FROM dbo.FP_vw_002_StatementMonthly
ORDER BY StatementMonth DESC, AccountNumber;

/* 5.8 Test the proc for the most recent account: asks for "the month after its latest month",
       so LM_Source should be Claim or Statement (not None) */
DECLARE @tAcc NVARCHAR(50), @tDate NVARCHAR(50);
SELECT TOP (1) @tAcc = AccountNumber,
               @tDate = CONVERT(NVARCHAR(10), DATEADD(MONTH, 1, StatementMonth), 23)
FROM dbo.FP_vw_002_StatementMonthly
WHERE AccountNumber <> N''
ORDER BY StatementMonth DESC, AccountNumber;
PRINT N'Test: EXEC dbo.FP_usp_001_LastMonthUsage @AccountNumber = ''' + ISNULL(@tAcc, N'?') + N''', @StatementDate = ''' + ISNULL(@tDate, N'?') + N'''';
EXEC dbo.FP_usp_001_LastMonthUsage @AccountNumber = @tAcc, @StatementDate = @tDate;

/* 5.9 Dependency check - every FP_/FPD_ object and the user TABLES it reads.
       Rows with UsesOtherTable = 'YES' still read something other than the two main tables:
       send me those objects and I will convert them. */
SELECT ObjectName     = o.name,
       ObjectType     = o.type_desc,
       ReadsTable     = ISNULL(dep.referenced_schema_name + N'.', N'') + dep.referenced_entity_name,
       UsesOtherTable = CASE WHEN dep.referenced_entity_name IN (N'Petrol Details', N'Petrol_Statements') THEN N'no' ELSE N'YES' END
FROM sys.objects AS o
JOIN sys.sql_expression_dependencies AS dep ON dep.referencing_id = o.object_id
JOIN sys.objects AS t
     ON t.name = dep.referenced_entity_name
    AND t.type = 'U'
    AND t.schema_id = ISNULL(SCHEMA_ID(dep.referenced_schema_name), SCHEMA_ID(N'dbo'))
WHERE o.name LIKE N'FP[_]%' OR o.name LIKE N'FPD[_]%'
ORDER BY UsesOtherTable DESC, o.name;
GO

SET NOEXEC OFF;
GO
