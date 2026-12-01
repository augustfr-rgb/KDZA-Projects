/* =====================================================================================
   FP_04 v3.0 - CHECKS   (run on az-san-data-ecm AFTER FP_04_v3.0_Cached_DropCreate.sql)
   Highlight ONE block and press F5. Each block is its own batch.
   Block 1 shows the speed - if it takes longer than ~30 seconds, stop and send me
   the timing + row counts before running the rest.
   ===================================================================================== */

/* ---------- 0. Cache state - CacheState must be OK, LastError empty */
SELECT CacheState = CASE WHEN IsDirty = 1 THEN N'DIRTY' ELSE N'OK' END, LastFullRefresh, RefreshSeconds,
       LastError, LastErrorAt
FROM dbo.FP_CacheState;
GO

/* ---------- 1. Row counts + speed. DetailRows = LineCacheRows, StatementRows = StatementCacheRows.
              Seconds should now be well under 1. */
DECLARE @t DATETIME2 = SYSDATETIME();
SELECT DetailRows         = (SELECT COUNT(*) FROM dbo.[Petrol Details]),
       LineCacheRows      = (SELECT COUNT(*) FROM dbo.FP_vw_000_PetrolLines),
       StatementRows      = (SELECT COUNT(*) FROM dbo.Petrol_Statements),
       StatementCacheRows = (SELECT COUNT(*) FROM dbo.FP_vw_000_Statements),
       MonthlyRows        = (SELECT COUNT(*) FROM dbo.FP_vw_002_StatementMonthly),
       Seconds            = DATEDIFF(MILLISECOND, @t, SYSDATETIME()) / 1000.0;
GO

/* ---------- 1b. Trigger test (changes nothing): touch one line, cache must still match */
BEGIN TRAN;
    UPDATE TOP (1) dbo.[Petrol Details] SET [Private] = [Private];
    SELECT TriggerTest = CASE WHEN (SELECT IsDirty FROM dbo.FP_CacheState) = 0 THEN N'OK' ELSE N'DIRTY - see block 0' END,
           LineCacheRows = (SELECT COUNT(*) FROM dbo.FP_LineCache),
           DetailRows    = (SELECT COUNT(*) FROM dbo.[Petrol Details]);
ROLLBACK;
GO

/* ---------- 2. How lines matched their header (Account / Name / None) */
SELECT MatchType, Lines = COUNT(*) FROM dbo.FP_vw_000_PetrolLines GROUP BY MatchType ORDER BY MatchType;
GO

/* ---------- 3. Unmatched lines (should be empty or small) */
SELECT TOP (100) StatementDateRaw, AccountNumber, CardHolder, Lines = COUNT(*), Amount = SUM(Amount)
FROM dbo.FP_vw_000_PetrolLines
WHERE MatchType = N'None' OR AccountKey = N'' OR StatementMonth IS NULL
GROUP BY StatementDateRaw, AccountNumber, CardHolder
ORDER BY Lines DESC;
GO

/* ---------- 4. Unreadable statement dates (should be empty) */
SELECT Source = N'Petrol_Statements', RawValue = StatementDateRaw, RowCnt = COUNT(*)
FROM dbo.FP_vw_000_Statements WHERE StatementMonth IS NULL GROUP BY StatementDateRaw
UNION ALL
SELECT N'Petrol Details', StatementDateRaw, COUNT(*)
FROM dbo.FP_vw_000_PetrolLines WHERE StatementMonth IS NULL GROUP BY StatementDateRaw;
GO

/* ---------- 5. Category split (anything in OTHER needs a rule) */
SELECT Category, SortValue, TransactionType, Lines = COUNT(*), Amount = SUM(Amount)
FROM dbo.FP_vw_000_PetrolLines
GROUP BY Category, SortValue, TransactionType
ORDER BY Category, Lines DESC;
GO

/* ---------- 6. Private split per month - CheckOK must be Yes */
SELECT TOP (50) AccountNumber, AccountHolder, StatementMonth,
       GrandTotal, PrivateTotal, BusinessTotal, PrivatePetrol, PrivateOil, PrivateToll, PrivateCount,
       CheckOK = CASE WHEN TotalSource = N'Header' OR BusinessTotal + PrivateTotal = GrandTotal THEN N'Yes' ELSE N'No' END
FROM dbo.FP_vw_002_StatementMonthly
ORDER BY StatementMonth DESC, AccountNumber;
GO

/* ---------- 7. Private lines (empty until the first form runs the new Workflow step) */
SELECT TOP (100) LineUID, CardHolder, AccountNumber, StatementMonth, TxnDate, Category, Amount,
       PrivateFlag, PrivateAmount, BusinessAmount
FROM dbo.FP_vw_000_PetrolLines
WHERE IsPrivate = 1
ORDER BY StatementMonth DESC, CardHolder;
GO

/* ---------- 8. Claimed flag split */
SELECT ProcessedRaw, ClaimRaw, IsClaimed, Lines = COUNT(*)
FROM dbo.FP_vw_000_PetrolLines
GROUP BY ProcessedRaw, ClaimRaw, IsClaimed
ORDER BY Lines DESC;
GO

/* ---------- 9. Reconcile lines vs StatementValue (latest 50) */
SELECT TOP (50) AccountNumber, AccountHolder, StatementMonth, StatementDate,
       LineTotal, BankChargeTotal, StatementValue, SQLValue,
       DiffToStatement = StatementValue - (LineTotal + BankChargeTotal),
       LineCount, HasHeader, TotalSource
FROM dbo.FP_vw_002_StatementMonthly
ORDER BY StatementMonth DESC, AccountNumber;
GO

/* ---------- 10. Proc test - LM_Source should be Claim or Statement */
DECLARE @tAcc NVARCHAR(50), @tDate NVARCHAR(50), @t DATETIME2 = SYSDATETIME();
SELECT TOP (1) @tAcc = AccountNumber,
               @tDate = CONVERT(NVARCHAR(10), DATEADD(MONTH, 1, StatementMonth), 23)
FROM dbo.FP_vw_002_StatementMonthly
WHERE AccountNumber <> N''
ORDER BY StatementMonth DESC, AccountNumber;
PRINT N'Test: EXEC dbo.FP_usp_001_LastMonthUsage @AccountNumber = ''' + ISNULL(@tAcc, N'?') + N''', @StatementDate = ''' + ISNULL(@tDate, N'?') + N'''';
EXEC dbo.FP_usp_001_LastMonthUsage @AccountNumber = @tAcc, @StatementDate = @tDate;
PRINT N'Proc seconds: ' + CAST(DATEDIFF(MILLISECOND, @t, SYSDATETIME()) / 1000.0 AS NVARCHAR(20));
GO

/* ---------- 11. FP_/FPD_ objects still reading any OTHER table (UsesOtherTable = YES) */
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
