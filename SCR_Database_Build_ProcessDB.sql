/* =====================================================================
   KDZA - Process Request v3  |  SCR_Database_Build.sql
   Target : ProcessDB - connect SSMS directly to ProcessDB
            (Azure SQL does not allow USE to switch databases)
   Routes : NEW        User > Manager > Consulting (BRD) > ECM > EXCO > ECM Build > UAT > Sign-off
            CHANGE_BRD User > Consulting (BRD) > ECM > GM > ECM Build
            CHANGE     User > ECM > GM > ECM Build
   Re-runnable. Section 0 removes v1 / v2 objects (TEST DATA ONLY) when the
   request table does not yet have the v3 RequestType column.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF DB_NAME() <> N'ProcessDB'
BEGIN
    DECLARE @msg NVARCHAR(200) = N'Connected to ' + DB_NAME() + N'. Connect SSMS to ProcessDB and run again.';
    RAISERROR(@msg, 16, 1);
    SET NOEXEC ON;   -- stops every following batch from running
END;
PRINT N'Connected to database: ' + DB_NAME();
GO

/* ---------------------------------------------------------------------
   0. Remove v1 / v2 objects (only if this database still has them)
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'dbo.SCR_001_Request', N'U') IS NOT NULL AND COL_LENGTH(N'dbo.SCR_001_Request', N'RequestType') IS NULL
BEGIN
    PRINT N'Older SCR version found - removing v1/v2 objects (test data).';
    DROP VIEW IF EXISTS dbo.SCR_vw_001_BoardMembers, dbo.SCR_vw_001_RequestHours, dbo.SCR_vw_002_RequestDashboard, dbo.SCR_vw_002_StepDurations,
                        dbo.SCR_vw_003_StepDurations, dbo.SCR_vw_003_Comments, dbo.SCR_vw_004_Comments, dbo.SCR_vw_004_HoursLog,
                        dbo.SCR_vw_005_OpenWIP, dbo.SCR_vw_006_BoardVotes,
                        dbo.SCR_vw_010_DashboardRequests, dbo.SCR_vw_011_DashboardHoursLog, dbo.SCR_vw_012_DashboardYears;
    DROP PROCEDURE IF EXISTS dbo.SCR_sp_001_UpsertRequest, dbo.SCR_sp_002_SaveBoardVotes, dbo.SCR_sp_002_SaveHoursLog;
    DROP TABLE IF EXISTS dbo.SCR_005_BoardVote, dbo.SCR_005_HoursLog, dbo.SCR_004_RoleMatrix,
                         dbo.SCR_003_Comment, dbo.SCR_002_StepHistory, dbo.SCR_001_Request;
END;
GO

/* ---------------------------------------------------------------------
   1. Tables
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'dbo.SCR_000_Stage', N'U') IS NULL
CREATE TABLE dbo.SCR_000_Stage (
    StageCode   VARCHAR(10)   NOT NULL CONSTRAINT PK_SCR_000_Stage PRIMARY KEY,
    StageName   NVARCHAR(50)  NOT NULL,
    StageOrder  TINYINT       NOT NULL,
    OwnerRole   NVARCHAR(50)  NOT NULL,
    TargetDays  DECIMAL(5,1)  NOT NULL
);
GO

IF OBJECT_ID(N'dbo.SCR_001_Request', N'U') IS NULL
CREATE TABLE dbo.SCR_001_Request (
    RequestID               INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SCR_001_Request PRIMARY KEY,
    RequestRef              AS ('SCR-' + RIGHT('00000' + CAST(RequestID AS VARCHAR(10)), 5)) PERSISTED,
    LFInstanceID            NVARCHAR(50)   NOT NULL CONSTRAINT UQ_SCR_001_Instance UNIQUE,
    CurrentStage            VARCHAR(10)    NOT NULL CONSTRAINT DF_SCR_001_Stage DEFAULT ('SUBMIT'),
    StatusText              NVARCHAR(30)   NOT NULL CONSTRAINT DF_SCR_001_Status DEFAULT (N'Open'),
    -- 0 Type
    RequestType             NVARCHAR(40)   NULL,          -- New process / Change to existing process
    RouteCode               VARCHAR(12)    NULL,          -- NEW / CHANGE_BRD / CHANGE
    BRDRequired             NVARCHAR(10)   NULL,          -- Yes / No / Not sure (change only)
    -- 1 Request
    RequestorName           NVARCHAR(150)  NULL,
    RequestorEmail          NVARCHAR(200)  NULL,
    Department              NVARCHAR(150)  NULL,
    LineManager             NVARCHAR(150)  NULL,
    ManagerLogin            NVARCHAR(150)  NULL,
    DateRequested           DATE           NULL,
    ProcessName             NVARCHAR(200)  NULL,
    ChangeType              NVARCHAR(100)  NULL,
    ChangeTypeOther         NVARCHAR(200)  NULL,
    Priority                NVARCHAR(10)   NULL,
    ExpectedDate            DATE           NULL,
    BusinessJustification   NVARCHAR(MAX)  NULL,
    RequestDescription      NVARCHAR(MAX)  NULL,
    ImpactIfNotDone         NVARCHAR(MAX)  NULL,
    -- 2 Manager
    ManagerDecision         NVARCHAR(50)   NULL,
    ManagerDecisionDate     DATE           NULL,
    -- 3 Consulting
    Consultant              NVARCHAR(150)  NULL,
    BRDDate                 DATE           NULL,
    BRDRef                  NVARCHAR(50)   NULL,
    BRDVersion              NVARCHAR(20)   NULL,
    BRDSummary              NVARCHAR(MAX)  NULL,
    ConsultHours            DECIMAL(9,2)   NULL,
    ConsultDecision         NVARCHAR(50)   NULL,
    -- 4 ECM
    ECMSupervisor           NVARCHAR(150)  NULL,
    SupervisorReviewDate    DATE           NULL,
    InScope                 NVARCHAR(5)    NULL,
    Feasible                NVARCHAR(5)    NULL,
    RiskLevel               NVARCHAR(10)   NULL,
    HoursQuoted             DECIMAL(9,2)   NULL,
    TargetDate              DATE           NULL,
    Developer               NVARCHAR(150)  NULL,
    DeveloperLogin          NVARCHAR(150)  NULL,
    SupervisorNotes         NVARCHAR(MAX)  NULL,
    SupervisorDecision      NVARCHAR(50)   NULL,
    -- 5 Approval (EXCO or GM)
    ApprovalBody            VARCHAR(10)    NULL,
    ApproverName            NVARCHAR(150)  NULL,
    ApprovalDate            DATE           NULL,
    ApprovalDecision        NVARCHAR(50)   NULL,
    ApprovalReason          NVARCHAR(MAX)  NULL,
    -- 6 Build
    WorkStartDate           DATE           NULL,
    WorkCompletionDate      DATE           NULL,
    HoursUsed               DECIMAL(9,2)   NULL,
    HoursTarget             NVARCHAR(20)   NULL,
    VarianceReason          NVARCHAR(MAX)  NULL,
    DocumentTypes           NVARCHAR(300)  NULL,
    WorkDone                NVARCHAR(MAX)  NULL,
    TestingPerformed        NVARCHAR(200)  NULL,
    BuildResult             NVARCHAR(30)   NULL,
    -- 7 UAT / 8 Sign-off
    UATBy                   NVARCHAR(150)  NULL,
    UATDate                 DATE           NULL,
    UATResult               NVARCHAR(40)   NULL,
    UATNotes                NVARCHAR(MAX)  NULL,
    SignoffBy               NVARCHAR(150)  NULL,
    SignoffDate             DATE           NULL,
    Satisfaction            TINYINT        NULL,
    SignoffDecision         NVARCHAR(40)   NULL,
    -- Audit
    CreatedOn               DATETIME2(0)   NOT NULL CONSTRAINT DF_SCR_001_Created DEFAULT (SYSDATETIME()),
    UpdatedOn               DATETIME2(0)   NOT NULL CONSTRAINT DF_SCR_001_Updated DEFAULT (SYSDATETIME()),
    ClosedOn                DATETIME2(0)   NULL
);
GO

IF OBJECT_ID(N'dbo.SCR_002_StepHistory', N'U') IS NULL
CREATE TABLE dbo.SCR_002_StepHistory (
    StepHistoryID  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SCR_002 PRIMARY KEY,
    RequestID      INT           NOT NULL CONSTRAINT FK_SCR_002_Req REFERENCES dbo.SCR_001_Request(RequestID),
    StageCode      VARCHAR(10)   NOT NULL,
    ActionTaken    NVARCHAR(150) NULL,
    ActionBy       NVARCHAR(150) NULL,
    NextStage      VARCHAR(10)   NULL,
    ActionOn       DATETIME2(0)  NOT NULL CONSTRAINT DF_SCR_002_On DEFAULT (SYSDATETIME())
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_SCR_002_Request')
    CREATE INDEX IX_SCR_002_Request ON dbo.SCR_002_StepHistory (RequestID, ActionOn);
GO
IF OBJECT_ID(N'dbo.SCR_003_Comment', N'U') IS NULL
CREATE TABLE dbo.SCR_003_Comment (
    CommentID    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SCR_003 PRIMARY KEY,
    RequestID    INT           NOT NULL CONSTRAINT FK_SCR_003_Req REFERENCES dbo.SCR_001_Request(RequestID),
    StageCode    VARCHAR(10)   NOT NULL,
    CommentBy    NVARCHAR(150) NOT NULL,
    CommentText  NVARCHAR(MAX) NOT NULL,
    CommentOn    DATETIME2(0)  NOT NULL CONSTRAINT DF_SCR_003_On DEFAULT (SYSDATETIME())
);
GO
IF OBJECT_ID(N'dbo.SCR_004_Setting', N'U') IS NULL
CREATE TABLE dbo.SCR_004_Setting (
    SettingKey    VARCHAR(50)   NOT NULL CONSTRAINT PK_SCR_004 PRIMARY KEY,
    SettingValue  NVARCHAR(100) NOT NULL,
    Description   NVARCHAR(200) NULL
);
GO
IF OBJECT_ID(N'dbo.SCR_005_HoursLog', N'U') IS NULL
CREATE TABLE dbo.SCR_005_HoursLog (
    HoursLogID   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SCR_005 PRIMARY KEY,
    RequestID    INT           NOT NULL CONSTRAINT FK_SCR_005_Req REFERENCES dbo.SCR_001_Request(RequestID),
    RowNo        INT           NOT NULL,
    WorkDate     DATE          NULL,
    Hours        DECIMAL(6,2)  NOT NULL,
    Activity     NVARCHAR(50)  NULL,
    Description  NVARCHAR(500) NULL,
    LoggedBy     NVARCHAR(150) NULL,
    SavedOn      DATETIME2(0)  NOT NULL CONSTRAINT DF_SCR_005_On DEFAULT (SYSDATETIME())
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_SCR_005_Request')
    CREATE INDEX IX_SCR_005_Request ON dbo.SCR_005_HoursLog (RequestID, WorkDate);
GO

/* ---------------------------------------------------------------------
   2. Seed data
   --------------------------------------------------------------------- */
MERGE dbo.SCR_000_Stage AS t
USING (VALUES
    ('SUBMIT',  N'Request',            1, N'Requestor',        1.0),
    ('MGR',     N'Manager Approval',   2, N'Line Manager',     2.0),
    ('CONSULT', N'Consulting - BRD',   3, N'Consulting',       5.0),
    ('SUP',     N'ECM Review & Quote', 4, N'ECM Supervisor',   2.0),
    ('EXCO',    N'EXCO Approval',      5, N'EXCO',             5.0),
    ('GM',      N'GM Approval',        5, N'General Manager',  2.0),
    ('BUILD',   N'ECM Build',          6, N'ECM Developer',   10.0),
    ('UAT',     N'UAT',                7, N'Requestor',        3.0),
    ('SIGNOFF', N'Sign-off',           8, N'Line Manager',     2.0),
    ('CLOSED',  N'Closed',             9, N'System',           0.0),
    ('REJECTED',N'Rejected',          10, N'System',           0.0)
) AS s (StageCode, StageName, StageOrder, OwnerRole, TargetDays)
ON t.StageCode = s.StageCode
WHEN MATCHED THEN UPDATE SET StageName = s.StageName, StageOrder = s.StageOrder, OwnerRole = s.OwnerRole, TargetDays = s.TargetDays
WHEN NOT MATCHED THEN INSERT VALUES (s.StageCode, s.StageName, s.StageOrder, s.OwnerRole, s.TargetDays);
DELETE dbo.SCR_000_Stage WHERE StageCode IN ('DEV','TRIAGE','BOARD');
GO
MERGE dbo.SCR_004_Setting AS t
USING (VALUES
    ('HoursTolerancePct', N'10', N'Overrun % still counted as target met (= form field SCR_Hours_Tolerance)'),
    ('TargetPct',         N'85', N'Dashboard goal: % of closed requests that must meet the hours target')
) AS s (SettingKey, SettingValue, Description)
ON t.SettingKey = s.SettingKey
WHEN NOT MATCHED THEN INSERT VALUES (s.SettingKey, s.SettingValue, s.Description);
GO

/* ---------------------------------------------------------------------
   3. Reporting views
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.SCR_vw_001_RequestHours
AS
WITH s AS (SELECT TolPct = TRY_CONVERT(DECIMAL(5,2), (SELECT SettingValue FROM dbo.SCR_004_Setting WHERE SettingKey = 'HoursTolerancePct'))),
h AS (SELECT RequestID, SUM(Hours) AS LoggedHours FROM dbo.SCR_005_HoursLog GROUP BY RequestID),
x AS (
    SELECT r.*, st.StageName AS CurrentStageName, st.OwnerRole AS WaitingOn, ISNULL(s.TolPct, 10) AS TolerancePct,
           ISNULL(r.HoursQuoted, 0) AS Q, ISNULL(h.LoggedHours, ISNULL(r.HoursUsed, 0)) AS U
    FROM dbo.SCR_001_Request r CROSS JOIN s
    LEFT JOIN h ON h.RequestID = r.RequestID
    LEFT JOIN dbo.SCR_000_Stage st ON st.StageCode = r.CurrentStage
)
SELECT RequestID, RequestRef, LFInstanceID, CurrentStage, CurrentStageName, WaitingOn, StatusText,
       ISNULL(RequestType, N'Change to existing process') AS RequestType,
       ISNULL(RouteCode, 'CHANGE') AS RouteCode, BRDRequired, BRDRef,
       Priority, RequestorName, Department, LineManager, ProcessName, ChangeType, RiskLevel,
       ECMSupervisor, ApprovalBody, ApproverName, ApprovalDecision, Developer, BuildResult, DocumentTypes, UATResult, SignoffDecision, Satisfaction,
       DateRequested, TargetDate, WorkStartDate, WorkCompletionDate, CreatedOn, ClosedOn,
       ISNULL(ConsultHours, 0) AS ConsultHours,
       Q AS HoursQuoted, U AS HoursUsed, Q - U AS HoursVariance,
       CASE WHEN Q = 0 THEN NULL ELSE CAST(U * 100.0 / Q AS DECIMAL(9,1)) END AS PctOfQuote,
       TolerancePct,
       CASE WHEN Q = 0 THEN N'Not quoted' WHEN U <= Q THEN N'Within target'
            WHEN U <= Q * (1 + TolerancePct / 100.0) THEN N'Within tolerance' ELSE N'Over target' END AS HoursTarget,
       CASE WHEN Q = 0 THEN NULL WHEN U <= Q * (1 + TolerancePct / 100.0) THEN 1 ELSE 0 END AS HoursTargetMet,
       CASE WHEN CurrentStage = 'REJECTED' THEN N'Not applicable'
            WHEN TargetDate IS NULL THEN N'No target date'
            WHEN CurrentStage IN ('CLOSED','UAT','SIGNOFF') AND ISNULL(WorkCompletionDate, CAST(ClosedOn AS DATE)) <= TargetDate THEN N'On time'
            WHEN CurrentStage IN ('CLOSED','UAT','SIGNOFF') THEN N'Late'
            WHEN CAST(SYSDATETIME() AS DATE) > TargetDate THEN N'Overdue' ELSE N'On track' END AS DateTarget,
       DATEDIFF(DAY, CreatedOn, COALESCE(ClosedOn, SYSDATETIME())) AS DaysOpen,
       YEAR(CreatedOn) AS CreatedYear, MONTH(CreatedOn) AS CreatedMonthNo, DATENAME(MONTH, CreatedOn) AS CreatedMonth
FROM x;
GO
CREATE OR ALTER VIEW dbo.SCR_vw_002_StepDurations
AS
SELECT h.StepHistoryID, h.RequestID, r.RequestRef, r.RouteCode, h.StageCode, st.StageName, st.StageOrder, h.ActionTaken, h.ActionBy, h.NextStage, h.ActionOn,
       COALESCE(LAG(h.ActionOn) OVER (PARTITION BY h.RequestID ORDER BY h.ActionOn, h.StepHistoryID), r.CreatedOn) AS StepStartedOn,
       CAST(DATEDIFF(MINUTE, COALESCE(LAG(h.ActionOn) OVER (PARTITION BY h.RequestID ORDER BY h.ActionOn, h.StepHistoryID), r.CreatedOn), h.ActionOn) / 60.0 AS DECIMAL(10,2)) AS HoursInStep,
       st.TargetDays
FROM dbo.SCR_002_StepHistory h
JOIN dbo.SCR_001_Request r ON r.RequestID = h.RequestID
LEFT JOIN dbo.SCR_000_Stage st ON st.StageCode = h.StageCode;
GO
CREATE OR ALTER VIEW dbo.SCR_vw_003_Comments
AS
SELECT c.CommentID, c.RequestID, r.RequestRef, c.StageCode, st.StageName, c.CommentBy, c.CommentText, c.CommentOn
FROM dbo.SCR_003_Comment c
JOIN dbo.SCR_001_Request r ON r.RequestID = c.RequestID
LEFT JOIN dbo.SCR_000_Stage st ON st.StageCode = c.StageCode;
GO
CREATE OR ALTER VIEW dbo.SCR_vw_004_HoursLog
AS
SELECT l.HoursLogID, l.RequestID, r.RequestRef, ISNULL(r.RequestType, N'Change to existing process') AS RequestType, r.ProcessName, r.Department, r.Developer,
       l.RowNo, l.WorkDate, YEAR(l.WorkDate) AS WorkYear, MONTH(l.WorkDate) AS WorkMonthNo, DATENAME(MONTH, l.WorkDate) AS WorkMonth,
       l.Hours, l.Activity, l.Description, l.LoggedBy, l.SavedOn
FROM dbo.SCR_005_HoursLog l
JOIN dbo.SCR_001_Request r ON r.RequestID = l.RequestID;
GO

/* ---------------------------------------------------------------------
   4. Stored procedures (Workflow SCR_WF_001_LogStep)
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.SCR_sp_001_UpsertRequest
    @LFInstanceID NVARCHAR(50), @CompletedStage VARCHAR(10), @NextStage VARCHAR(10),
    @RequestType NVARCHAR(40) = NULL, @RouteCode VARCHAR(12) = NULL, @BRDRequired NVARCHAR(10) = NULL,
    @RequestorName NVARCHAR(150) = NULL, @RequestorEmail NVARCHAR(200) = NULL, @Department NVARCHAR(150) = NULL,
    @LineManager NVARCHAR(150) = NULL, @ManagerLogin NVARCHAR(150) = NULL, @DateRequested NVARCHAR(30) = NULL,
    @ProcessName NVARCHAR(200) = NULL, @ChangeType NVARCHAR(100) = NULL, @ChangeTypeOther NVARCHAR(200) = NULL,
    @Priority NVARCHAR(10) = NULL, @ExpectedDate NVARCHAR(30) = NULL, @BusinessJustification NVARCHAR(MAX) = NULL,
    @RequestDescription NVARCHAR(MAX) = NULL, @ImpactIfNotDone NVARCHAR(MAX) = NULL,
    @ManagerDecision NVARCHAR(50) = NULL, @ManagerDecisionDate NVARCHAR(30) = NULL,
    @Consultant NVARCHAR(150) = NULL, @BRDDate NVARCHAR(30) = NULL, @BRDRef NVARCHAR(50) = NULL, @BRDVersion NVARCHAR(20) = NULL,
    @BRDSummary NVARCHAR(MAX) = NULL, @ConsultHours NVARCHAR(20) = NULL, @ConsultDecision NVARCHAR(50) = NULL,
    @ECMSupervisor NVARCHAR(150) = NULL, @SupervisorReviewDate NVARCHAR(30) = NULL, @InScope NVARCHAR(5) = NULL,
    @Feasible NVARCHAR(5) = NULL, @RiskLevel NVARCHAR(10) = NULL, @HoursQuoted NVARCHAR(20) = NULL,
    @TargetDate NVARCHAR(30) = NULL, @Developer NVARCHAR(150) = NULL, @DeveloperLogin NVARCHAR(150) = NULL,
    @SupervisorNotes NVARCHAR(MAX) = NULL, @SupervisorDecision NVARCHAR(50) = NULL,
    @ApprovalBody VARCHAR(10) = NULL, @ApproverName NVARCHAR(150) = NULL, @ApprovalDate NVARCHAR(30) = NULL,
    @ApprovalDecision NVARCHAR(50) = NULL, @ApprovalReason NVARCHAR(MAX) = NULL,
    @WorkStartDate NVARCHAR(30) = NULL, @WorkCompletionDate NVARCHAR(30) = NULL, @HoursUsed NVARCHAR(20) = NULL,
    @HoursTarget NVARCHAR(20) = NULL, @VarianceReason NVARCHAR(MAX) = NULL, @DocumentTypes NVARCHAR(300) = NULL,
    @WorkDone NVARCHAR(MAX) = NULL, @TestingPerformed NVARCHAR(200) = NULL, @BuildResult NVARCHAR(30) = NULL,
    @UATBy NVARCHAR(150) = NULL, @UATDate NVARCHAR(30) = NULL, @UATResult NVARCHAR(40) = NULL, @UATNotes NVARCHAR(MAX) = NULL,
    @SignoffBy NVARCHAR(150) = NULL, @SignoffDate NVARCHAR(30) = NULL, @Satisfaction NVARCHAR(5) = NULL, @SignoffDecision NVARCHAR(40) = NULL,
    @ActionBy NVARCHAR(150) = NULL, @ActionTaken NVARCHAR(150) = NULL, @NewComment NVARCHAR(MAX) = NULL,
    @RequestRef VARCHAR(20) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @id INT;
    BEGIN TRAN;
    SELECT @id = RequestID FROM dbo.SCR_001_Request WITH (UPDLOCK, HOLDLOCK) WHERE LFInstanceID = @LFInstanceID;
    IF @id IS NULL
    BEGIN
        INSERT dbo.SCR_001_Request (LFInstanceID, CurrentStage) VALUES (@LFInstanceID, ISNULL(NULLIF(@NextStage, ''), 'SUBMIT'));
        SET @id = SCOPE_IDENTITY();
    END;
    UPDATE dbo.SCR_001_Request SET
        CurrentStage          = ISNULL(NULLIF(@NextStage, ''), CurrentStage),
        StatusText            = CASE ISNULL(NULLIF(@NextStage, ''), CurrentStage) WHEN 'CLOSED' THEN N'Completed' WHEN 'REJECTED' THEN N'Rejected'
                                     WHEN 'SUBMIT' THEN N'Awaiting requestor' ELSE N'Open' END,
        RequestType           = ISNULL(NULLIF(@RequestType, ''), RequestType),
        RouteCode             = ISNULL(NULLIF(@RouteCode, ''), RouteCode),
        BRDRequired           = ISNULL(NULLIF(@BRDRequired, ''), BRDRequired),
        RequestorName         = ISNULL(NULLIF(@RequestorName, ''), RequestorName),
        RequestorEmail        = ISNULL(NULLIF(@RequestorEmail, ''), RequestorEmail),
        Department            = ISNULL(NULLIF(@Department, ''), Department),
        LineManager           = ISNULL(NULLIF(@LineManager, ''), LineManager),
        ManagerLogin          = ISNULL(NULLIF(@ManagerLogin, ''), ManagerLogin),
        DateRequested         = ISNULL(TRY_CONVERT(DATE, NULLIF(@DateRequested, '')), DateRequested),
        ProcessName           = ISNULL(NULLIF(@ProcessName, ''), ProcessName),
        ChangeType            = ISNULL(NULLIF(@ChangeType, ''), ChangeType),
        ChangeTypeOther       = ISNULL(NULLIF(@ChangeTypeOther, ''), ChangeTypeOther),
        Priority              = ISNULL(NULLIF(@Priority, ''), Priority),
        ExpectedDate          = ISNULL(TRY_CONVERT(DATE, NULLIF(@ExpectedDate, '')), ExpectedDate),
        BusinessJustification = ISNULL(NULLIF(@BusinessJustification, ''), BusinessJustification),
        RequestDescription    = ISNULL(NULLIF(@RequestDescription, ''), RequestDescription),
        ImpactIfNotDone       = ISNULL(NULLIF(@ImpactIfNotDone, ''), ImpactIfNotDone),
        ManagerDecision       = ISNULL(NULLIF(@ManagerDecision, ''), ManagerDecision),
        ManagerDecisionDate   = ISNULL(TRY_CONVERT(DATE, NULLIF(@ManagerDecisionDate, '')), ManagerDecisionDate),
        Consultant            = ISNULL(NULLIF(@Consultant, ''), Consultant),
        BRDDate               = ISNULL(TRY_CONVERT(DATE, NULLIF(@BRDDate, '')), BRDDate),
        BRDRef                = ISNULL(NULLIF(@BRDRef, ''), BRDRef),
        BRDVersion            = ISNULL(NULLIF(@BRDVersion, ''), BRDVersion),
        BRDSummary            = ISNULL(NULLIF(@BRDSummary, ''), BRDSummary),
        ConsultHours          = ISNULL(TRY_CONVERT(DECIMAL(9,2), NULLIF(@ConsultHours, '')), ConsultHours),
        ConsultDecision       = ISNULL(NULLIF(@ConsultDecision, ''), ConsultDecision),
        ECMSupervisor         = ISNULL(NULLIF(@ECMSupervisor, ''), ECMSupervisor),
        SupervisorReviewDate  = ISNULL(TRY_CONVERT(DATE, NULLIF(@SupervisorReviewDate, '')), SupervisorReviewDate),
        InScope               = ISNULL(NULLIF(@InScope, ''), InScope),
        Feasible              = ISNULL(NULLIF(@Feasible, ''), Feasible),
        RiskLevel             = ISNULL(NULLIF(@RiskLevel, ''), RiskLevel),
        HoursQuoted           = ISNULL(TRY_CONVERT(DECIMAL(9,2), NULLIF(@HoursQuoted, '')), HoursQuoted),
        TargetDate            = ISNULL(TRY_CONVERT(DATE, NULLIF(@TargetDate, '')), TargetDate),
        Developer             = ISNULL(NULLIF(@Developer, ''), Developer),
        DeveloperLogin        = ISNULL(NULLIF(@DeveloperLogin, ''), DeveloperLogin),
        SupervisorNotes       = ISNULL(NULLIF(@SupervisorNotes, ''), SupervisorNotes),
        SupervisorDecision    = ISNULL(NULLIF(@SupervisorDecision, ''), SupervisorDecision),
        ApprovalBody          = ISNULL(NULLIF(@ApprovalBody, ''), ApprovalBody),
        ApproverName          = ISNULL(NULLIF(@ApproverName, ''), ApproverName),
        ApprovalDate          = ISNULL(TRY_CONVERT(DATE, NULLIF(@ApprovalDate, '')), ApprovalDate),
        ApprovalDecision      = ISNULL(NULLIF(@ApprovalDecision, ''), ApprovalDecision),
        ApprovalReason        = ISNULL(NULLIF(@ApprovalReason, ''), ApprovalReason),
        WorkStartDate         = ISNULL(TRY_CONVERT(DATE, NULLIF(@WorkStartDate, '')), WorkStartDate),
        WorkCompletionDate    = ISNULL(TRY_CONVERT(DATE, NULLIF(@WorkCompletionDate, '')), WorkCompletionDate),
        HoursUsed             = ISNULL(TRY_CONVERT(DECIMAL(9,2), NULLIF(@HoursUsed, '')), HoursUsed),
        HoursTarget           = ISNULL(NULLIF(@HoursTarget, ''), HoursTarget),
        VarianceReason        = ISNULL(NULLIF(@VarianceReason, ''), VarianceReason),
        DocumentTypes         = ISNULL(NULLIF(@DocumentTypes, ''), DocumentTypes),
        WorkDone              = ISNULL(NULLIF(@WorkDone, ''), WorkDone),
        TestingPerformed      = ISNULL(NULLIF(@TestingPerformed, ''), TestingPerformed),
        BuildResult           = ISNULL(NULLIF(@BuildResult, ''), BuildResult),
        UATBy                 = ISNULL(NULLIF(@UATBy, ''), UATBy),
        UATDate               = ISNULL(TRY_CONVERT(DATE, NULLIF(@UATDate, '')), UATDate),
        UATResult             = ISNULL(NULLIF(@UATResult, ''), UATResult),
        UATNotes              = ISNULL(NULLIF(@UATNotes, ''), UATNotes),
        SignoffBy             = ISNULL(NULLIF(@SignoffBy, ''), SignoffBy),
        SignoffDate           = ISNULL(TRY_CONVERT(DATE, NULLIF(@SignoffDate, '')), SignoffDate),
        Satisfaction          = ISNULL(TRY_CONVERT(TINYINT, NULLIF(@Satisfaction, '')), Satisfaction),
        SignoffDecision       = ISNULL(NULLIF(@SignoffDecision, ''), SignoffDecision),
        ClosedOn              = CASE WHEN @NextStage IN ('CLOSED', 'REJECTED') THEN SYSDATETIME() ELSE ClosedOn END,
        UpdatedOn             = SYSDATETIME()
    WHERE RequestID = @id;
    INSERT dbo.SCR_002_StepHistory (RequestID, StageCode, ActionTaken, ActionBy, NextStage)
    VALUES (@id, ISNULL(NULLIF(@CompletedStage, ''), 'SUBMIT'), @ActionTaken, @ActionBy, @NextStage);
    IF NULLIF(LTRIM(RTRIM(@NewComment)), '') IS NOT NULL
        INSERT dbo.SCR_003_Comment (RequestID, StageCode, CommentBy, CommentText)
        VALUES (@id, ISNULL(NULLIF(@CompletedStage, ''), 'SUBMIT'), ISNULL(NULLIF(@ActionBy, ''), N'Unknown'), @NewComment);
    COMMIT;
    SELECT @RequestRef = RequestRef FROM dbo.SCR_001_Request WHERE RequestID = @id;
    SELECT @RequestRef AS RequestRef, @id AS RequestID;
END;
GO
/* Replaces the hours rows from SCR_Hours_Log_JSON: [{"d":"2026-11-24","h":2.5,"a":"Development","c":"..."}] */
CREATE OR ALTER PROCEDURE dbo.SCR_sp_002_SaveHoursLog
    @LFInstanceID NVARCHAR(50), @HoursJson NVARCHAR(MAX), @LoggedBy NVARCHAR(150) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @id INT = (SELECT RequestID FROM dbo.SCR_001_Request WHERE LFInstanceID = @LFInstanceID);
    IF @id IS NULL OR ISJSON(@HoursJson) <> 1 RETURN;
    BEGIN TRAN;
        DELETE dbo.SCR_005_HoursLog WHERE RequestID = @id;
        INSERT dbo.SCR_005_HoursLog (RequestID, RowNo, WorkDate, Hours, Activity, Description, LoggedBy)
        SELECT @id, CAST(j.[key] AS INT) + 1, COALESCE(TRY_CONVERT(DATE, x.d, 23), TRY_CONVERT(DATE, x.d, 103)),
               ISNULL(TRY_CONVERT(DECIMAL(6,2), x.h), 0), NULLIF(x.a, ''), NULLIF(x.c, ''), @LoggedBy
        FROM OPENJSON(@HoursJson) j
        CROSS APPLY OPENJSON(j.[value]) WITH (d NVARCHAR(30) '$.d', h NVARCHAR(20) '$.h', a NVARCHAR(50) '$.a', c NVARCHAR(500) '$.c') x
        WHERE ISNULL(TRY_CONVERT(DECIMAL(6,2), x.h), 0) > 0;
        UPDATE dbo.SCR_001_Request SET HoursUsed = (SELECT SUM(Hours) FROM dbo.SCR_005_HoursLog WHERE RequestID = @id), UpdatedOn = SYSDATETIME() WHERE RequestID = @id;
    COMMIT;
END;
GO

/* 5. Permissions - replace [lf_forms_user] */
-- GRANT SELECT  ON dbo.SCR_vw_001_RequestHours  TO [lf_forms_user];
-- GRANT SELECT  ON dbo.SCR_vw_002_StepDurations TO [lf_forms_user];
-- GRANT SELECT  ON dbo.SCR_vw_003_Comments      TO [lf_forms_user];
-- GRANT SELECT  ON dbo.SCR_vw_004_HoursLog      TO [lf_forms_user];
-- GRANT EXECUTE ON dbo.SCR_sp_001_UpsertRequest TO [lf_forms_user];
-- GRANT EXECUTE ON dbo.SCR_sp_002_SaveHoursLog  TO [lf_forms_user];
GO

/* 6. Smoke test (rolled back) - expect NEW route, 10 / 10.5 h, Within tolerance */
BEGIN TRAN;
    DECLARE @ref VARCHAR(20);
    EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID = N'TEST-0001', @CompletedStage = 'SUP', @NextStage = 'EXCO',
         @RequestType = N'New process', @RouteCode = 'NEW', @RequestorName = N'Test User', @ProcessName = N'Smoke test',
         @BRDRef = N'BRD-TEST', @ConsultHours = N'6', @HoursQuoted = N'10', @TargetDate = N'2026-12-31',
         @ActionBy = N'Test Supervisor', @ActionTaken = N'Recommend for approval', @NewComment = N'Smoke test', @RequestRef = @ref OUTPUT;
    EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID = N'TEST-0001',
         @HoursJson = N'[{"d":"2026-11-24","h":6,"a":"Development","c":"Build"},{"d":"24/11/2026","h":4.5,"a":"Testing","c":"UAT"}]';
    SELECT RequestRef, RequestType, RouteCode, CurrentStageName, ConsultHours, HoursQuoted, HoursUsed, HoursTarget, HoursTargetMet
    FROM dbo.SCR_vw_001_RequestHours WHERE LFInstanceID = N'TEST-0001';
ROLLBACK;
PRINT N'SCR v3 database objects created / updated successfully in ProcessDB.';
GO
SET NOEXEC OFF;
GO
