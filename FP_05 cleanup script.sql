/* =====================================================================================
   FP_05  CLEANUP - remove petrol-process objects that v3.0 does NOT use
   -------------------------------------------------------------------------------------
   RUN ON : az-san-data-ecm   (after FP_04_v3.0_Cached_DropCreate.sql)

   STEP 1 : run as-is  (@Mode = 'PREVIEW')  -> nothing is changed, you get a list.
   STEP 2 : review the list. Anything you still need -> add it to #Keep (section 1).
   STEP 3 : set @Mode = 'DROP' and run again.

   SAFETY
     - Only looks at objects whose name starts with FP_ / FPD_ or contains "Petrol".
     - Never touches the v3.0 objects, the two main tables, FP_PermBackup, or
       anything those objects depend on.
     - BLOCKED = another object outside this list still uses it -> not removed.
     - Every view / proc / function / trigger definition is saved to
       dbo.FP_DroppedObjects before it is dropped (restore = copy Definition, run it).
     - Tables are NOT deleted by default: they are MOVED to schema [fp_archive]
       (data kept, out of dbo). Set @TableAction = 'DROP' to delete them for good.
     - Laserfiche Forms / Workflow / Power BI queries are NOT visible to SQL Server.
       Check the LastUsed column and your lookups before choosing DROP.
   ===================================================================================== */
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @Mode        NVARCHAR(10) = N'PREVIEW';   -- 'PREVIEW' | 'DROP'
DECLARE @TableAction NVARCHAR(10) = N'ARCHIVE';   -- 'ARCHIVE' | 'DROP'

/* =====================================================================================
   1. KEEP LIST - v3.0 objects + main tables (add your own at the bottom)
   ===================================================================================== */
IF OBJECT_ID(N'tempdb..#Keep') IS NOT NULL DROP TABLE #Keep;
CREATE TABLE #Keep (ObjName NVARCHAR(128) COLLATE DATABASE_DEFAULT PRIMARY KEY);
INSERT #Keep (ObjName) VALUES
    /* main tables */
    (N'Petrol Details'), (N'Petrol_Statements'),
    /* v3.0 */
    (N'FP_trg_PetrolDetails_Cache'), (N'FP_trg_PetrolStatements_Cache'),
    (N'FP_usp_000_MatchLines'), (N'FP_usp_000_RefreshCache'),
    (N'FP_usp_001_LastMonthUsage'), (N'FP_usp_002_SetLinePrivate'),
    (N'FP_vw_000_StatementsParse'), (N'FP_vw_000_PetrolLinesParse'),
    (N'FP_vw_000_Statements'), (N'FP_vw_000_PetrolLines'),
    (N'FP_vw_001_ClaimMonthly'), (N'FP_vw_002_StatementMonthly'),
    (N'FP_StatementCache'), (N'FP_LineCache'), (N'FP_CacheState'),
    (N'FP_fn_001_ParseMonth'), (N'FP_fn_002_AccountKey'), (N'FP_fn_003_ParseDate'),
    (N'FP_fn_004_NameKey'), (N'FP_fn_005_ToMoney'),
    (N'FP_tf_001_ParseDate'), (N'FP_tf_002_AccountKey'), (N'FP_tf_003_NameKey'), (N'FP_tf_004_ToMoney'),
    /* admin */
    (N'FP_PermBackup'), (N'FP_DroppedObjects');
    /* ---- ADD ANYTHING ELSE YOU STILL USE HERE, e.g. the Power BI dashboard view: ----
    INSERT #Keep (ObjName) VALUES (N'FPD_vw_001_PetrolDashboard'), (N'FPD_syn_UserDetails');
    ------------------------------------------------------------------------------------ */

/* anything a kept object depends on is kept too (repeat until nothing new) */
DECLARE @added INT = 1;
WHILE @added > 0
BEGIN
    INSERT #Keep (ObjName)
    SELECT DISTINCT d.referenced_entity_name COLLATE DATABASE_DEFAULT
    FROM sys.sql_expression_dependencies AS d
    JOIN sys.objects AS r ON r.object_id = d.referencing_id
    JOIN #Keep AS k       ON k.ObjName = r.name COLLATE DATABASE_DEFAULT
    WHERE d.referenced_entity_name IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM #Keep AS k2 WHERE k2.ObjName = d.referenced_entity_name COLLATE DATABASE_DEFAULT);
    SET @added = @@ROWCOUNT;
END

/* =====================================================================================
   2. CANDIDATES
   ===================================================================================== */
IF OBJECT_ID(N'tempdb..#Cand') IS NOT NULL DROP TABLE #Cand;
CREATE TABLE #Cand
(
    ObjId      INT PRIMARY KEY,
    ObjName    NVARCHAR(128) COLLATE DATABASE_DEFAULT,
    ObjType    NVARCHAR(20)  COLLATE DATABASE_DEFAULT,
    DropKind   NVARCHAR(20)  COLLATE DATABASE_DEFAULT,
    DropOrder  INT,
    ParentTbl  NVARCHAR(128) COLLATE DATABASE_DEFAULT NULL,
    RowCnt     BIGINT NULL,
    LastUsed   DATETIME NULL,
    UsedBy     NVARCHAR(2000) COLLATE DATABASE_DEFAULT NULL,
    Action     NVARCHAR(40)  COLLATE DATABASE_DEFAULT NULL
);

INSERT #Cand (ObjId, ObjName, ObjType, DropKind, DropOrder, ParentTbl)
SELECT o.object_id, o.name COLLATE DATABASE_DEFAULT,
       CASE o.type WHEN 'U' THEN N'TABLE' WHEN 'V' THEN N'VIEW' WHEN 'P' THEN N'PROCEDURE'
                   WHEN 'TR' THEN N'TRIGGER' WHEN 'SN' THEN N'SYNONYM' ELSE N'FUNCTION' END,
       CASE o.type WHEN 'U' THEN N'TABLE' WHEN 'V' THEN N'VIEW' WHEN 'P' THEN N'PROCEDURE'
                   WHEN 'TR' THEN N'TRIGGER' WHEN 'SN' THEN N'SYNONYM' ELSE N'FUNCTION' END,
       CASE o.type WHEN 'TR' THEN 1 WHEN 'P' THEN 2 WHEN 'V' THEN 3 WHEN 'SN' THEN 5 WHEN 'U' THEN 6 ELSE 4 END,
       OBJECT_NAME(o.parent_object_id)
FROM sys.objects AS o
WHERE o.schema_id = SCHEMA_ID(N'dbo')
  AND o.type IN ('U', 'V', 'P', 'FN', 'IF', 'TF', 'TR', 'SN')
  AND o.is_ms_shipped = 0
  AND (   o.name LIKE N'FP[_]%' OR o.name LIKE N'FPD[_]%' OR o.name LIKE N'%Petrol%'
       OR (o.type = 'TR' AND OBJECT_NAME(o.parent_object_id) IN (N'Petrol Details', N'Petrol_Statements')))
  AND o.name COLLATE DATABASE_DEFAULT NOT IN (SELECT ObjName FROM #Keep);

/* row counts (tables) */
UPDATE c SET RowCnt = (SELECT SUM(p.rows) FROM sys.partitions AS p WHERE p.object_id = c.ObjId AND p.index_id IN (0, 1))
FROM #Cand AS c WHERE c.ObjType = N'TABLE';

/* last used since the last server restart (procs / tables) - empty = not seen since restart */
UPDATE c SET LastUsed = ps.last_execution_time
FROM #Cand AS c
JOIN (SELECT object_id, last_execution_time = MAX(last_execution_time)
      FROM sys.dm_exec_procedure_stats WHERE database_id = DB_ID() GROUP BY object_id) AS ps
  ON ps.object_id = c.ObjId;

UPDATE c SET LastUsed = u.LastRead
FROM #Cand AS c
JOIN (SELECT object_id,
             LastRead = MAX((SELECT MAX(x) FROM (VALUES (last_user_seek), (last_user_scan), (last_user_lookup), (last_user_update)) AS v(x)))
      FROM sys.dm_db_index_usage_stats WHERE database_id = DB_ID() GROUP BY object_id) AS u
  ON u.object_id = c.ObjId
WHERE c.ObjType IN (N'TABLE', N'VIEW');

/* used by an object that is NOT being removed -> BLOCKED */
UPDATE c
SET UsedBy = STUFF((SELECT DISTINCT N', ' + r.name COLLATE DATABASE_DEFAULT
                    FROM sys.sql_expression_dependencies AS d
                    JOIN sys.objects AS r ON r.object_id = d.referencing_id
                    WHERE d.referenced_entity_name COLLATE DATABASE_DEFAULT = c.ObjName
                      AND r.object_id NOT IN (SELECT ObjId FROM #Cand)
                    FOR XML PATH(N''), TYPE).value(N'.', N'NVARCHAR(2000)'), 1, 2, N'')
FROM #Cand AS c;

UPDATE #Cand
SET Action = CASE WHEN UsedBy IS NOT NULL THEN N'BLOCKED (in use)'
                  WHEN ObjType = N'TABLE' AND @TableAction = N'ARCHIVE' THEN N'MOVE to fp_archive'
                  ELSE N'DROP' END;

/* =====================================================================================
   3. PREVIEW GRID (always shown)
   ===================================================================================== */
SELECT Mode = @Mode, ObjectName = ObjName, ObjType, ParentTable = ParentTbl, Rows = RowCnt,
       LastUsedSinceRestart = LastUsed, UsedBy, PlannedAction = Action
FROM #Cand
ORDER BY CASE WHEN Action LIKE N'BLOCKED%' THEN 0 ELSE 1 END, DropOrder, ObjName;

DECLARE @n INT = (SELECT COUNT(*) FROM #Cand WHERE Action NOT LIKE N'BLOCKED%');
DECLARE @b INT = (SELECT COUNT(*) FROM #Cand WHERE Action LIKE N'BLOCKED%');
PRINT N'FP_05: ' + CAST(@n AS NVARCHAR(10)) + N' object(s) to remove, ' + CAST(@b AS NVARCHAR(10)) + N' blocked.';

IF @Mode <> N'DROP'
BEGIN
    PRINT N'FP_05: PREVIEW only - nothing changed. Review the grid, add keepers to #Keep, then set @Mode = ''DROP''.';
    RETURN;
END

/* =====================================================================================
   4. DROP MODE
   ===================================================================================== */
IF OBJECT_ID(N'dbo.FP_DroppedObjects', N'U') IS NULL
    CREATE TABLE dbo.FP_DroppedObjects
    (
        Id         INT IDENTITY(1,1) PRIMARY KEY,
        DroppedAt  DATETIME2(0) NOT NULL DEFAULT (SYSDATETIME()),
        ObjName    NVARCHAR(128) COLLATE DATABASE_DEFAULT NOT NULL,
        ObjType    NVARCHAR(20)  COLLATE DATABASE_DEFAULT NOT NULL,
        Action     NVARCHAR(40)  COLLATE DATABASE_DEFAULT NOT NULL,
        Definition NVARCHAR(MAX) COLLATE DATABASE_DEFAULT NULL
    );

IF @TableAction = N'ARCHIVE' AND SCHEMA_ID(N'fp_archive') IS NULL
    EXEC (N'CREATE SCHEMA fp_archive AUTHORIZATION dbo;');

/* save definitions first (code objects; synonyms -> their target) */
INSERT dbo.FP_DroppedObjects (ObjName, ObjType, Action, Definition)
SELECT c.ObjName, c.ObjType, c.Action,
       COALESCE(OBJECT_DEFINITION(c.ObjId),
                (SELECT N'CREATE SYNONYM dbo.' + QUOTENAME(s.name) + N' FOR ' + s.base_object_name
                 FROM sys.synonyms AS s WHERE s.object_id = c.ObjId))
FROM #Cand AS c
WHERE c.Action NOT LIKE N'BLOCKED%';

/* drop in order; repeat passes so views on views fall away cleanly */
DECLARE @pass INT = 1, @done INT = 1, @ok INT = 0, @fail INT = 0;
DECLARE @name SYSNAME, @kind NVARCHAR(20), @act NVARCHAR(40), @sql NVARCHAR(MAX);
IF OBJECT_ID(N'tempdb..#Err') IS NOT NULL DROP TABLE #Err;
CREATE TABLE #Err (ObjName NVARCHAR(128) COLLATE DATABASE_DEFAULT, Msg NVARCHAR(2000));

WHILE @pass <= 5 AND @done > 0
BEGIN
    SET @done = 0;
    TRUNCATE TABLE #Err;

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT ObjName, DropKind, Action FROM #Cand
        WHERE Action NOT LIKE N'BLOCKED%' AND OBJECT_ID(N'dbo.' + QUOTENAME(ObjName)) IS NOT NULL
        ORDER BY DropOrder, ObjName;
    OPEN cur;
    FETCH NEXT FROM cur INTO @name, @kind, @act;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = CASE WHEN @act = N'MOVE to fp_archive'
                        THEN N'ALTER SCHEMA fp_archive TRANSFER dbo.' + QUOTENAME(@name) + N';'
                        ELSE N'DROP ' + @kind + N' dbo.' + QUOTENAME(@name) + N';' END;
        BEGIN TRY
            EXEC (@sql);
            SET @done += 1; SET @ok += 1;
            PRINT N'  ' + @sql;
        END TRY
        BEGIN CATCH
            INSERT #Err VALUES (@name, ERROR_MESSAGE());
        END CATCH
        FETCH NEXT FROM cur INTO @name, @kind, @act;
    END
    CLOSE cur; DEALLOCATE cur;
    SET @pass += 1;
END

SET @fail = (SELECT COUNT(*) FROM #Err);
PRINT N'FP_05: removed ' + CAST(@ok AS NVARCHAR(10)) + N', failed ' + CAST(@fail AS NVARCHAR(10))
    + N'. Definitions saved in dbo.FP_DroppedObjects.';

IF @fail > 0
    SELECT FailedObject = ObjName, Error = Msg FROM #Err;

/* what is left of the process */
SELECT Remaining = o.name, o.type_desc, o.create_date
FROM sys.objects AS o
WHERE o.schema_id = SCHEMA_ID(N'dbo')
  AND (o.name LIKE N'FP[_]%' OR o.name LIKE N'FPD[_]%' OR o.name LIKE N'%Petrol%')
ORDER BY o.type_desc, o.name;
GO

/* =====================================================================================
   RESTORE ONE OBJECT (if needed)
     code   : SELECT Definition FROM dbo.FP_DroppedObjects WHERE ObjName = N'...';  -> copy, run
     table  : ALTER SCHEMA dbo TRANSFER fp_archive.[TableName];
   ===================================================================================== */
