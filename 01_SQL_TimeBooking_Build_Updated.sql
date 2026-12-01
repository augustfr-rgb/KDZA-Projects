/* =====================================================================================
   CSSD SOLUTIONS TIME BOOKING  -  SQL BUILD SCRIPT
   -------------------------------------------------------------------------------------
   Database   : AZ-SAN-DATA-ECM   (server az-san-data-p02 / 172.20.181.133)
   Prefix     : TB_  (Time Booking)   Tables 001..  Views TB_vw_001..  Procs TB_usp_001..
   Used by    : Laserfiche Forms 12 (Classic Designer) lookups  +  Laserfiche Workflow
   Re-runnable: YES  (IF OBJECT_ID / CREATE OR ALTER)

   OBJECTS
     Tables  dbo.TB_001_Booking              - one row per submitted time booking (header)
             dbo.TB_002_BookingLine          - one row per "Work For Today" collection row
             dbo.TB_003_ExceptionLog         - workflow error log
     Views   dbo.TB_vw_001_LastBooking       - LAST BOOKING CARD lookup (1 row per employee)
             dbo.TB_vw_002_Customer          - Customer auto-complete / fill lookup
             dbo.TB_vw_003_Service           - Service auto-complete / rate lookup
             dbo.TB_vw_004_BookingReport     - flat reporting view (header + lines)
     Procs   dbo.TB_usp_001_Booking_Submit   - MAIN: header + all lines from JSON (1 call)
             dbo.TB_usp_002_Line_Insert      - FALLBACK: one line per call (For Each Row)
             dbo.TB_usp_003_Booking_Recalc   - recalculates header totals from lines
             dbo.TB_usp_004_Exception_Write  - workflow Try/Catch logger

   PRE-CHECK: OPENJSON needs database compatibility level 130 or higher.
       SELECT name, compatibility_level FROM sys.databases WHERE name = DB_NAME();
   NOTE: Azure SQL - connect directly to AZ-SAN-DATA-ECM (USE is not required).
   Time zone: South Africa has no DST, so SA time = UTC + 2h.
   ===================================================================================== */

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* =====================================================================================
   1. TABLES
   ===================================================================================== */

/* ---------- 1.1  dbo.TB_001_Booking  (header) ---------- */
IF OBJECT_ID(N'dbo.TB_001_Booking', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.TB_001_Booking
    (
        BookingID              INT IDENTITY(1,1) NOT NULL
                               CONSTRAINT PK_TB_001_Booking PRIMARY KEY CLUSTERED,
        BookingRef             AS ('TB-' + RIGHT('000000' + CAST(BookingID AS VARCHAR(10)), 6)) PERSISTED,
        LFInstanceID           NVARCHAR(50)   NULL,
        UserName               NVARCHAR(150)  NULL,
        UserDisplay            NVARCHAR(150)  NOT NULL,
        Division               NVARCHAR(20)   NULL,
        WorkDate               DATE           NOT NULL,
        BookingYear            AS (YEAR(WorkDate)) PERSISTED,
        BookingMonth           AS (DATENAME(MONTH, WorkDate)),
        AtWorkStatus           NVARCHAR(30)   NOT NULL CONSTRAINT DF_TB_001_AtWork      DEFAULT (N'Yes'),
        TotalBillableHours     DECIMAL(6,2)   NOT NULL CONSTRAINT DF_TB_001_TBH         DEFAULT (0),
        TotalNonBillableHours  DECIMAL(6,2)   NOT NULL CONSTRAINT DF_TB_001_TNBH        DEFAULT (0),
        TotalHours             AS (TotalBillableHours + TotalNonBillableHours) PERSISTED,
        TotalBillableValue     DECIMAL(18,2)  NOT NULL CONSTRAINT DF_TB_001_TBV         DEFAULT (0),
        TotalNonBillableValue  DECIMAL(18,2)  NOT NULL CONSTRAINT DF_TB_001_TNBV        DEFAULT (0),
        LineCount              INT            NOT NULL CONSTRAINT DF_TB_001_LineCount   DEFAULT (0),
        IsOverEightHours       AS (CASE WHEN TotalBillableHours + TotalNonBillableHours > 8 THEN 1 ELSE 0 END),
        SubmittedOn            DATETIME2(0)   NOT NULL CONSTRAINT DF_TB_001_SubmittedOn DEFAULT (DATEADD(HOUR, 2, SYSUTCDATETIME()))
    );
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_TB_001_Booking_User_Date' AND object_id = OBJECT_ID(N'dbo.TB_001_Booking'))
    CREATE NONCLUSTERED INDEX IX_TB_001_Booking_User_Date
        ON dbo.TB_001_Booking (UserDisplay, WorkDate DESC, SubmittedOn DESC)
        INCLUDE (AtWorkStatus, TotalBillableHours, TotalNonBillableHours, UserName);
GO

/* Prevents duplicate headers if the workflow is retried for the same Forms instance */
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'UX_TB_001_Booking_LFInstance' AND object_id = OBJECT_ID(N'dbo.TB_001_Booking'))
    CREATE UNIQUE NONCLUSTERED INDEX UX_TB_001_Booking_LFInstance
        ON dbo.TB_001_Booking (LFInstanceID)
        WHERE LFInstanceID IS NOT NULL;
GO

/* ---------- 1.2  dbo.TB_002_BookingLine  (collection rows) ---------- */
IF OBJECT_ID(N'dbo.TB_002_BookingLine', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.TB_002_BookingLine
    (
        LineID              INT IDENTITY(1,1) NOT NULL
                            CONSTRAINT PK_TB_002_BookingLine PRIMARY KEY CLUSTERED,
        BookingID           INT            NOT NULL
                            CONSTRAINT FK_TB_002_BookingLine_Booking
                            REFERENCES dbo.TB_001_Booking (BookingID) ON DELETE CASCADE,
        LineNumber          INT            NOT NULL,
        CustomerName        NVARCHAR(255)  NULL,
        CustomerCode        NVARCHAR(50)   NULL,
        CustomerActive      NVARCHAR(20)   NULL,
        InternalExternal    NVARCHAR(50)   NULL,
        ContractSLAHours    NVARCHAR(20)   NULL,
        ServiceDescription  NVARCHAR(255)  NULL,
        ServiceRate         DECIMAL(18,2)  NOT NULL CONSTRAINT DF_TB_002_Rate     DEFAULT (0),
        IsBillable          BIT            NOT NULL CONSTRAINT DF_TB_002_Billable DEFAULT (1),
        Hours               DECIMAL(5,2)   NOT NULL CONSTRAINT DF_TB_002_Hours    DEFAULT (0),
        BillableHours       AS (CAST(CASE WHEN IsBillable = 1 THEN Hours ELSE 0 END AS DECIMAL(5,2))) PERSISTED,
        NonBillableHours    AS (CAST(CASE WHEN IsBillable = 0 THEN Hours ELSE 0 END AS DECIMAL(5,2))) PERSISTED,
        BillableValue       AS (CAST(CASE WHEN IsBillable = 1 THEN Hours * ServiceRate ELSE 0 END AS DECIMAL(18,2))) PERSISTED,
        NonBillableValue    AS (CAST(CASE WHEN IsBillable = 0 THEN Hours * ServiceRate ELSE 0 END AS DECIMAL(18,2))) PERSISTED,
        WorkDescription     NVARCHAR(MAX)  NULL,
        CreatedOn           DATETIME2(0)   NOT NULL CONSTRAINT DF_TB_002_CreatedOn DEFAULT (DATEADD(HOUR, 2, SYSUTCDATETIME()))
    );
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_TB_002_BookingLine_Booking' AND object_id = OBJECT_ID(N'dbo.TB_002_BookingLine'))
    CREATE NONCLUSTERED INDEX IX_TB_002_BookingLine_Booking
        ON dbo.TB_002_BookingLine (BookingID, LineNumber);
GO

/* ---------- 1.3  dbo.TB_003_ExceptionLog ---------- */
IF OBJECT_ID(N'dbo.TB_003_ExceptionLog', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.TB_003_ExceptionLog
    (
        ExceptionID     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_TB_003_ExceptionLog PRIMARY KEY,
        ProcessName     NVARCHAR(100)  NULL,
        StepName        NVARCHAR(200)  NULL,
        Reference       NVARCHAR(200)  NULL,
        ErrorMessage    NVARCHAR(MAX)  NULL,
        LFInstanceID    NVARCHAR(50)   NULL,
        LoggedOn        DATETIME2(0)   NOT NULL CONSTRAINT DF_TB_003_LoggedOn DEFAULT (DATEADD(HOUR, 2, SYSUTCDATETIME()))
    );
END
GO

/* =====================================================================================
   2. VIEWS
   ===================================================================================== */

/* ---------- 2.1  dbo.TB_vw_001_LastBooking  -> drives the "Last Time Booking" card ----------
   One row per employee. Forms lookup: WHEN UserDisplay (form) = Employee (view).
   Dates are returned as text (yyyy-MM-dd / yyyy-MM-dd HH:mm) so the JS can parse them safely.
   The UNION ALL block falls back to the legacy view dbo.vw_LastTimeLoggedRecording for staff
   who have not yet submitted on the new process. Delete that block once the legacy view is retired.
   ------------------------------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.TB_vw_001_LastBooking
AS
WITH ranked AS
(
    SELECT  b.*,
            ROW_NUMBER() OVER (PARTITION BY b.UserDisplay
                               ORDER BY b.WorkDate DESC, b.SubmittedOn DESC, b.BookingID DESC) AS rn
    FROM    dbo.TB_001_Booking b
),
month_stats AS
(
    SELECT  UserDisplay,
            COUNT(*)        AS BookingsThisMonth,
            SUM(TotalHours) AS HoursThisMonth
    FROM    dbo.TB_001_Booking
    WHERE   WorkDate >= DATEFROMPARTS(YEAR(DATEADD(HOUR, 2, SYSUTCDATETIME())),
                                      MONTH(DATEADD(HOUR, 2, SYSUTCDATETIME())), 1)
    GROUP BY UserDisplay
)
SELECT  r.UserDisplay                                        AS Employee,
        r.UserName                                           AS UserName,
        r.BookingRef                                         AS LastBookingRef,
        CONVERT(VARCHAR(10), r.WorkDate, 23)                 AS LastWorkDate,
        CONVERT(VARCHAR(16), r.SubmittedOn, 120)             AS LastSubmittedOn,
        r.AtWorkStatus                                       AS LastAtWorkStatus,
        CAST(r.TotalHours            AS DECIMAL(6,2))        AS LastTotalHours,
        CAST(r.TotalBillableHours    AS DECIMAL(6,2))        AS LastBillableHours,
        CAST(r.TotalNonBillableHours AS DECIMAL(6,2))        AS LastNonBillableHours,
        ISNULL(m.BookingsThisMonth, 0)                       AS BookingsThisMonth,
        CAST(ISNULL(m.HoursThisMonth, 0) AS DECIMAL(8,2))    AS HoursThisMonth,
        CAST('TB' AS VARCHAR(10))                            AS Source
FROM    ranked r
LEFT JOIN month_stats m ON m.UserDisplay = r.UserDisplay
WHERE   r.rn = 1

UNION ALL

/* ---- Legacy fallback (old process) ---- */
SELECT  l.Employee,
        NULL,
        NULL,
        CONVERT(VARCHAR(10), CAST(l.LastSubmit AS DATE), 23),
        CONVERT(VARCHAR(16), l.LastSubmit, 120),
        NULL,
        NULL,
        NULL,
        NULL,
        0,
        CAST(0 AS DECIMAL(8,2)),
        CAST('Legacy' AS VARCHAR(10))
FROM   (SELECT  Employee,
                MAX(TRY_CONVERT(DATETIME2(0), DateOfSubmit)) AS LastSubmit
        FROM    dbo.vw_LastTimeLoggedRecording
        GROUP BY Employee) l
WHERE   l.LastSubmit IS NOT NULL
  AND   NOT EXISTS (SELECT 1 FROM dbo.TB_001_Booking b WHERE b.UserDisplay = l.Employee);
GO

/* ---------- 2.2  dbo.TB_vw_002_Customer  (actual 7-column customer table) ----------
   Source row structure supplied:
       1 | Sol-83241 | 123 MDS | 0 | NULL | Gauteng | Sandton

   The source table does not contain a column named Active. To prevent another invalid-column
   error, this block reads the actual source column names by ordinal position and aliases them
   to stable names for Laserfiche Forms. The fourth source value is returned unchanged as
   CustomerActive because the supplied data does not establish whether 0 means active,
   inactive, or not deleted.
   ----------------------------------------------------------------------------------------- */
IF OBJECT_ID(N'dbo.tblSolutionCustomerListing', N'U') IS NULL
    THROW 50020, N'Required table dbo.tblSolutionCustomerListing does not exist.', 1;

IF (SELECT COUNT(*) FROM sys.columns
    WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing')) < 7
    THROW 50021, N'dbo.tblSolutionCustomerListing must contain at least seven columns.', 1;

DECLARE @TB_CustomerCodeColumn SYSNAME;
DECLARE @TB_ClientColumn       SYSNAME;
DECLARE @TB_ActiveColumn       SYSNAME;
DECLARE @TB_SLAColumn          SYSNAME;
DECLARE @TB_ProvinceColumn     SYSNAME;
DECLARE @TB_CityColumn         SYSNAME;
DECLARE @TB_CustomerViewSql    NVARCHAR(MAX);

SELECT @TB_CustomerCodeColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 2;

SELECT @TB_ClientColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 3;

SELECT @TB_ActiveColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 4;

SELECT @TB_SLAColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 5;

SELECT @TB_ProvinceColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 6;

SELECT @TB_CityColumn = QUOTENAME(name)
FROM sys.columns
WHERE object_id = OBJECT_ID(N'dbo.tblSolutionCustomerListing') AND column_id = 7;

SET @TB_CustomerViewSql = N'
CREATE OR ALTER VIEW dbo.TB_vw_002_Customer
AS
SELECT
    CONVERT(NVARCHAR(255), c.' + @TB_ClientColumn + N')       AS Client,
    CONVERT(NVARCHAR(50),  c.' + @TB_CustomerCodeColumn + N') AS ClientCode,
    CONVERT(NVARCHAR(20),  c.' + @TB_ActiveColumn + N')       AS CustomerActive,
    CONVERT(NVARCHAR(20),  c.' + @TB_SLAColumn + N')          AS ContractSLAHours,
    CONVERT(NVARCHAR(100), c.' + @TB_ProvinceColumn + N')     AS Province,
    CONVERT(NVARCHAR(100), c.' + @TB_CityColumn + N')         AS City
FROM dbo.tblSolutionCustomerListing AS c;';

EXEC sys.sp_executesql @TB_CustomerViewSql;
GO

/* ---------- 2.3  dbo.TB_vw_003_Service  (wraps the existing service listing) ---------- */
CREATE OR ALTER VIEW dbo.TB_vw_003_Service
AS
SELECT  s.ServiceDescription,
        s.Rate
FROM    dbo.tblSolutionsServiceListing s;
GO

/* ---------- 2.4  dbo.TB_vw_004_BookingReport  (Excel / Power BI) ---------- */
CREATE OR ALTER VIEW dbo.TB_vw_004_BookingReport
AS
SELECT  b.BookingID,
        b.BookingRef,
        b.LFInstanceID,
        b.UserName,
        b.UserDisplay,
        b.Division,
        b.WorkDate,
        b.BookingYear,
        b.BookingMonth,
        b.AtWorkStatus,
        b.TotalBillableHours,
        b.TotalNonBillableHours,
        b.TotalHours,
        b.IsOverEightHours,
        b.SubmittedOn,
        l.LineID,
        l.LineNumber,
        l.CustomerName,
        l.CustomerCode,
        l.InternalExternal,
        l.ServiceDescription,
        l.ServiceRate,
        l.IsBillable,
        l.Hours,
        l.BillableHours,
        l.NonBillableHours,
        l.BillableValue,
        l.NonBillableValue,
        l.WorkDescription
FROM    dbo.TB_001_Booking b
LEFT JOIN dbo.TB_002_BookingLine l ON l.BookingID = b.BookingID;
GO

/* =====================================================================================
   3. STORED PROCEDURES
   ===================================================================================== */

/* ---------- 3.1  dbo.TB_usp_003_Booking_Recalc  (created first - called by 001 and 002) ---------- */
CREATE OR ALTER PROCEDURE dbo.TB_usp_003_Booking_Recalc
    @BookingID INT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE  b
    SET     TotalBillableHours    = CAST(ISNULL(x.BH,  0) AS DECIMAL(6,2)),
            TotalNonBillableHours = CAST(ISNULL(x.NBH, 0) AS DECIMAL(6,2)),
            TotalBillableValue    = CAST(ISNULL(x.BV,  0) AS DECIMAL(18,2)),
            TotalNonBillableValue = CAST(ISNULL(x.NBV, 0) AS DECIMAL(18,2)),
            LineCount             = ISNULL(x.Cnt, 0)
    FROM    dbo.TB_001_Booking b
    OUTER APPLY
    (
        SELECT  SUM(l.BillableHours)    AS BH,
                SUM(l.NonBillableHours) AS NBH,
                SUM(l.BillableValue)    AS BV,
                SUM(l.NonBillableValue) AS NBV,
                COUNT(*)                AS Cnt
        FROM    dbo.TB_002_BookingLine l
        WHERE   l.BookingID = b.BookingID
    ) x
    WHERE   b.BookingID = @BookingID;
END
GO

/* ---------- 3.2  dbo.TB_usp_001_Booking_Submit  (MAIN - one Custom Query in Workflow) ----------
   @LinesJson is built by the form JavaScript into the hidden field LinesJson, e.g.
   [{"LineNumber":1,"Customer":"ABC Ltd","CustomerCode":"C001","CustomerActive":"Yes",
     "InternalExternal":"External","ContractSLAHours":"10","Service":"Consulting",
     "ServiceRate":950,"IsBillable":"1","Hours":2.5,"Description":"Workflow fixes"}]
   Returns 1 row: BookingID, BookingRef, TotalBillableHours, TotalNonBillableHours, TotalHours, LineCount, Result
   ------------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.TB_usp_001_Booking_Submit
    @LFInstanceID   NVARCHAR(50)   = NULL,
    @UserName       NVARCHAR(150)  = NULL,
    @UserDisplay    NVARCHAR(150),
    @Division       NVARCHAR(20)   = NULL,
    @WorkDate       NVARCHAR(30),
    @AtWorkStatus   NVARCHAR(30)   = N'Yes',
    @LinesJson      NVARCHAR(MAX)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @w          NVARCHAR(30) = LTRIM(RTRIM(ISNULL(@WorkDate, N'')));
    DECLARE @dWork      DATE;
    DECLARE @BookingID  INT;

    /* Accept yyyy-MM-dd, yyyy/MM/dd hh:mm:ss (LF token) or dd/MM/yyyy */
    IF @w LIKE N'[0-3][0-9]/[0-1][0-9]/[12][0-9][0-9][0-9]%'
        SET @dWork = TRY_CONVERT(DATE, LEFT(@w, 10), 103);
    ELSE
        SET @dWork = TRY_CONVERT(DATE, REPLACE(LEFT(@w, 10), N'/', N'-'), 23);

    IF @dWork IS NULL
        THROW 50001, N'TB_usp_001_Booking_Submit: WorkDate could not be converted to a date.', 1;

    IF NULLIF(LTRIM(RTRIM(@UserDisplay)), N'') IS NULL
        THROW 50002, N'TB_usp_001_Booking_Submit: UserDisplay is required.', 1;

    IF NULLIF(LTRIM(RTRIM(@LinesJson)), N'') IS NOT NULL AND ISJSON(@LinesJson) = 0
        THROW 50003, N'TB_usp_001_Booking_Submit: LinesJson is not valid JSON.', 1;

    SET @AtWorkStatus = ISNULL(NULLIF(LTRIM(RTRIM(@AtWorkStatus)), N''), N'Yes');

    /* Idempotent: a workflow retry for the same instance returns the existing booking */
    IF NULLIF(@LFInstanceID, N'') IS NOT NULL
       AND EXISTS (SELECT 1 FROM dbo.TB_001_Booking WHERE LFInstanceID = @LFInstanceID)
    BEGIN
        SELECT  BookingID, BookingRef, TotalBillableHours, TotalNonBillableHours, TotalHours, LineCount,
                CAST(N'Existing' AS NVARCHAR(20)) AS Result
        FROM    dbo.TB_001_Booking
        WHERE   LFInstanceID = @LFInstanceID;
        RETURN;
    END

    BEGIN TRANSACTION;

        INSERT INTO dbo.TB_001_Booking (LFInstanceID, UserName, UserDisplay, Division, WorkDate, AtWorkStatus)
        VALUES (NULLIF(@LFInstanceID, N''), NULLIF(@UserName, N''), LTRIM(RTRIM(@UserDisplay)),
                NULLIF(@Division, N''), @dWork, @AtWorkStatus);

        SET @BookingID = SCOPE_IDENTITY();

        IF @AtWorkStatus = N'Yes' AND ISJSON(@LinesJson) = 1
        BEGIN
            INSERT INTO dbo.TB_002_BookingLine
                   (BookingID, LineNumber, CustomerName, CustomerCode, CustomerActive, InternalExternal,
                    ContractSLAHours, ServiceDescription, ServiceRate, IsBillable, Hours, WorkDescription)
            SELECT  @BookingID,
                    ISNULL(j.LineNumber, ROW_NUMBER() OVER (ORDER BY (SELECT NULL))),
                    NULLIF(LTRIM(RTRIM(j.Customer)), N''),
                    NULLIF(LTRIM(RTRIM(j.CustomerCode)), N''),
                    NULLIF(LTRIM(RTRIM(j.CustomerActive)), N''),
                    NULLIF(LTRIM(RTRIM(j.InternalExternal)), N''),
                    NULLIF(LTRIM(RTRIM(j.ContractSLAHours)), N''),
                    NULLIF(LTRIM(RTRIM(j.Service)), N''),
                    ISNULL(TRY_CONVERT(DECIMAL(18,2), j.ServiceRate), 0),
                    CASE WHEN UPPER(LTRIM(RTRIM(ISNULL(j.IsBillable, N'1')))) IN (N'1', N'YES', N'TRUE', N'Y') THEN 1 ELSE 0 END,
                    ISNULL(TRY_CONVERT(DECIMAL(5,2), j.Hours), 0),
                    NULLIF(LTRIM(RTRIM(j.[Description])), N'')
            FROM    OPENJSON(@LinesJson)
                    WITH (
                        LineNumber        INT            '$.LineNumber',
                        Customer          NVARCHAR(255)  '$.Customer',
                        CustomerCode      NVARCHAR(50)   '$.CustomerCode',
                        CustomerActive    NVARCHAR(20)   '$.CustomerActive',
                        InternalExternal  NVARCHAR(50)   '$.InternalExternal',
                        ContractSLAHours  NVARCHAR(20)   '$.ContractSLAHours',
                        Service           NVARCHAR(255)  '$.Service',
                        ServiceRate       NVARCHAR(50)   '$.ServiceRate',
                        IsBillable        NVARCHAR(10)   '$.IsBillable',
                        Hours             NVARCHAR(20)   '$.Hours',
                        [Description]     NVARCHAR(MAX)  '$.Description'
                    ) AS j
            WHERE   ISNULL(TRY_CONVERT(DECIMAL(5,2), j.Hours), 0) > 0
               OR   NULLIF(LTRIM(RTRIM(j.Customer)), N'') IS NOT NULL;
        END

        EXEC dbo.TB_usp_003_Booking_Recalc @BookingID = @BookingID;

    COMMIT TRANSACTION;

    SELECT  BookingID, BookingRef, TotalBillableHours, TotalNonBillableHours, TotalHours, LineCount,
            CAST(N'Created' AS NVARCHAR(20)) AS Result
    FROM    dbo.TB_001_Booking
    WHERE   BookingID = @BookingID;
END
GO

/* ---------- 3.3  dbo.TB_usp_002_Line_Insert  (FALLBACK - Workflow "For Each Row") ----------
   Use only if you prefer looping the collection in Workflow instead of LinesJson.
   Flow: call TB_usp_001 with @LinesJson = NULL (creates header) -> For Each Row -> this proc.
   ------------------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.TB_usp_002_Line_Insert
    @BookingID          INT,
    @LineNumber         INT            = NULL,
    @Customer           NVARCHAR(255)  = NULL,
    @CustomerCode       NVARCHAR(50)   = NULL,
    @CustomerActive     NVARCHAR(20)   = NULL,
    @InternalExternal   NVARCHAR(50)   = NULL,
    @ContractSLAHours   NVARCHAR(20)   = NULL,
    @Service            NVARCHAR(255)  = NULL,
    @ServiceRate        NVARCHAR(50)   = NULL,
    @IsBillable         NVARCHAR(10)   = N'Yes',
    @Hours              NVARCHAR(20)   = NULL,
    @Description        NVARCHAR(MAX)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.TB_001_Booking WHERE BookingID = @BookingID)
        THROW 50010, N'TB_usp_002_Line_Insert: BookingID does not exist.', 1;

    IF @LineNumber IS NULL
        SELECT @LineNumber = ISNULL(MAX(LineNumber), 0) + 1
        FROM   dbo.TB_002_BookingLine WHERE BookingID = @BookingID;

    INSERT INTO dbo.TB_002_BookingLine
           (BookingID, LineNumber, CustomerName, CustomerCode, CustomerActive, InternalExternal,
            ContractSLAHours, ServiceDescription, ServiceRate, IsBillable, Hours, WorkDescription)
    VALUES (@BookingID, @LineNumber,
            NULLIF(LTRIM(RTRIM(@Customer)), N''),
            NULLIF(LTRIM(RTRIM(@CustomerCode)), N''),
            NULLIF(LTRIM(RTRIM(@CustomerActive)), N''),
            NULLIF(LTRIM(RTRIM(@InternalExternal)), N''),
            NULLIF(LTRIM(RTRIM(@ContractSLAHours)), N''),
            NULLIF(LTRIM(RTRIM(@Service)), N''),
            ISNULL(TRY_CONVERT(DECIMAL(18,2), REPLACE(REPLACE(@ServiceRate, N'R', N''), N' ', N'')), 0),
            CASE WHEN UPPER(LTRIM(RTRIM(ISNULL(@IsBillable, N'Yes')))) IN (N'1', N'YES', N'TRUE', N'Y') THEN 1 ELSE 0 END,
            ISNULL(TRY_CONVERT(DECIMAL(5,2), REPLACE(@Hours, N',', N'.')), 0),
            NULLIF(LTRIM(RTRIM(@Description)), N''));

    EXEC dbo.TB_usp_003_Booking_Recalc @BookingID = @BookingID;
END
GO

/* ---------- 3.4  dbo.TB_usp_004_Exception_Write  (Workflow Catch branch) ---------- */
CREATE OR ALTER PROCEDURE dbo.TB_usp_004_Exception_Write
    @ProcessName    NVARCHAR(100)  = N'TB Time Booking',
    @StepName       NVARCHAR(200)  = NULL,
    @Reference      NVARCHAR(200)  = NULL,
    @ErrorMessage   NVARCHAR(MAX)  = NULL,
    @LFInstanceID   NVARCHAR(50)   = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.TB_003_ExceptionLog (ProcessName, StepName, Reference, ErrorMessage, LFInstanceID)
    VALUES (@ProcessName, @StepName, @Reference, @ErrorMessage, @LFInstanceID);
END
GO

/* =====================================================================================
   4. PERMISSIONS  (replace [LF_SERVICE_LOGIN] with the SQL login used by Forms + Workflow)
   ===================================================================================== */
-- GRANT SELECT  ON dbo.TB_vw_001_LastBooking      TO [LF_SERVICE_LOGIN];
-- GRANT SELECT  ON dbo.TB_vw_002_Customer         TO [LF_SERVICE_LOGIN];
-- GRANT SELECT  ON dbo.TB_vw_003_Service          TO [LF_SERVICE_LOGIN];
-- GRANT SELECT  ON dbo.TB_vw_004_BookingReport    TO [LF_SERVICE_LOGIN];
-- GRANT EXECUTE ON dbo.TB_usp_001_Booking_Submit  TO [LF_SERVICE_LOGIN];
-- GRANT EXECUTE ON dbo.TB_usp_002_Line_Insert     TO [LF_SERVICE_LOGIN];
-- GRANT EXECUTE ON dbo.TB_usp_003_Booking_Recalc  TO [LF_SERVICE_LOGIN];
-- GRANT EXECUTE ON dbo.TB_usp_004_Exception_Write TO [LF_SERVICE_LOGIN];
GO

/* =====================================================================================
   5. SMOKE TEST  (run manually, then roll back)
   ===================================================================================== */
/*
BEGIN TRAN;
    EXEC dbo.TB_usp_001_Booking_Submit
         @LFInstanceID = N'TEST-0001',
         @UserName     = N'afrauenstein',
         @UserDisplay  = N'August Frauenstein',
         @Division     = N'ECM',
         @WorkDate     = N'2026-10-09',
         @AtWorkStatus = N'Yes',
         @LinesJson    = N'[{"LineNumber":1,"Customer":"Test Client","CustomerCode":"T001","Service":"Consulting","ServiceRate":950,"IsBillable":"1","Hours":6.5,"Description":"Build"},
                           {"LineNumber":2,"Customer":"KDZA Internal","CustomerCode":"INT","Service":"Admin","ServiceRate":0,"IsBillable":"0","Hours":2.75,"Description":"Admin"}]';

    SELECT * FROM dbo.TB_vw_001_LastBooking   WHERE Employee = N'August Frauenstein';
    SELECT * FROM dbo.TB_vw_004_BookingReport WHERE LFInstanceID = N'TEST-0001';
ROLLBACK TRAN;
*/
