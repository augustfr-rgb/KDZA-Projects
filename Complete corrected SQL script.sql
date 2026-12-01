/* KDZA Direct Sales: rerunnable Power BI demo dataset and views
   Dummy records are isolated in DS_900/DS_901 and marked IsDummyData = 1.
   Time measures use elapsed clock hours. Replace with a business-calendar
   calculation in production if weekends/public holidays must be excluded. */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.DS_901_PowerBIDemoStep', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.DS_901_PowerBIDemoStep
    (
        ProcessStepID bigint IDENTITY(1,1) NOT NULL CONSTRAINT PK_DS_901 PRIMARY KEY,
        ProcessID int NOT NULL,
        StageNo int NOT NULL,
        StepKey nvarchar(100) NOT NULL,
        StageName nvarchar(100) NOT NULL,
        Department nvarchar(100) NULL,
        AssignedTo nvarchar(150) NULL,
        StepStartDate datetime2(0) NOT NULL,
        StepCompletedDate datetime2(0) NULL,
        TargetHours decimal(10,2) NOT NULL,
        StepStatus nvarchar(30) NOT NULL,
        Outcome nvarchar(100) NULL,
        IsRework bit NOT NULL CONSTRAINT DF_DS901_Rework DEFAULT (0),
        ReworkReason nvarchar(500) NULL,
        IsDummyData bit NOT NULL CONSTRAINT DF_DS901_Dummy DEFAULT (1),
        CreatedOn datetime2(0) NOT NULL CONSTRAINT DF_DS901_Created DEFAULT (SYSDATETIME())
    );
END;
GO

IF OBJECT_ID(N'dbo.DS_900_PowerBIDemoProcess', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.DS_900_PowerBIDemoProcess
    (
        ProcessID int IDENTITY(1,1) NOT NULL CONSTRAINT PK_DS_900 PRIMARY KEY,
        DealReference nvarchar(50) NOT NULL,
        QuotationNumber nvarchar(50) NULL,
        CustomerName nvarchar(200) NOT NULL,
        CustomerType nvarchar(50) NOT NULL,
        DealType nvarchar(150) NOT NULL,
        PaymentOption nvarchar(50) NULL,
        DealValue decimal(18,2) NOT NULL,
        DeviceCount int NOT NULL,
        SalesRepresentative nvarchar(150) NULL,
        Division nvarchar(100) NULL,
        Region nvarchar(100) NULL,
        CurrentStageNo int NOT NULL,
        CurrentStage nvarchar(100) NOT NULL,
        ProcessStatus nvarchar(50) NOT NULL,
        ProcessStartDate datetime2(0) NOT NULL,
        TargetCompletionDate datetime2(0) NULL,
        ProcessCompletedDate datetime2(0) NULL,
        ReworkCount int NOT NULL CONSTRAINT DF_DS900_Rework DEFAULT (0),
        IsDummyData bit NOT NULL CONSTRAINT DF_DS900_Dummy DEFAULT (1),
        CreatedOn datetime2(0) NOT NULL CONSTRAINT DF_DS900_Created DEFAULT (SYSDATETIME())
    );
END;
GO

/* Add the FK only when it does not already exist. */
IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = N'FK_DS901_DS900')
BEGIN
    ALTER TABLE dbo.DS_901_PowerBIDemoStep WITH CHECK
    ADD CONSTRAINT FK_DS901_DS900 FOREIGN KEY (ProcessID)
        REFERENCES dbo.DS_900_PowerBIDemoProcess(ProcessID);
END;
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.DS_900_PowerBIDemoProcess') AND name = N'UX_DS900_DealReference')
    CREATE UNIQUE INDEX UX_DS900_DealReference ON dbo.DS_900_PowerBIDemoProcess(DealReference);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.DS_901_PowerBIDemoStep') AND name = N'IX_DS901_ProcessStage')
    CREATE INDEX IX_DS901_ProcessStage ON dbo.DS_901_PowerBIDemoStep(ProcessID, StageNo);
GO

BEGIN TRY
    BEGIN TRANSACTION;

    DELETE s
    FROM dbo.DS_901_PowerBIDemoStep AS s
    INNER JOIN dbo.DS_900_PowerBIDemoProcess AS p ON p.ProcessID = s.ProcessID
    WHERE p.IsDummyData = 1;

    DELETE FROM dbo.DS_900_PowerBIDemoProcess WHERE IsDummyData = 1;

    INSERT dbo.DS_900_PowerBIDemoProcess
    (DealReference,QuotationNumber,CustomerName,CustomerType,DealType,PaymentOption,DealValue,DeviceCount,
     SalesRepresentative,Division,Region,CurrentStageNo,CurrentStage,ProcessStatus,ProcessStartDate,
     TargetCompletionDate,ProcessCompletedDate,ReworkCount,IsDummyData)
    VALUES
    (N'DS-DEMO-0001',N'Q240118',N'Quantum Foods (Pty) Ltd',N'Existing',N'CIPC Registered Entity',N'Rental',545000,2,N'Lebo Dlamini',N'Direct Sales',N'Western Cape',8,N'Billing release',N'Completed','2026-10-01T08:00:00','2026-10-15T17:00:00','2026-10-14T15:30:00',0,1),
    (N'DS-DEMO-0002',N'Q240119',N'Contour Logistics',N'New',N'CIPC Registered Entity',N'Cash',185000,1,N'Ayesha Khan',N'Direct Sales',N'Gauteng',5,N'SAP order',N'In Progress','2026-10-06T09:00:00','2026-10-20T17:00:00',NULL,1,1),
    (N'DS-DEMO-0003',N'Q240120',N'Ubuntu Technical College',N'New',N'Public School',N'Lease',890000,6,N'Thabo Molefe',N'Government',N'Gauteng',3,N'Finance approval',N'Waiting','2026-10-10T08:30:00','2026-10-28T17:00:00',NULL,0,1),
    (N'DS-DEMO-0004',N'Q240121',N'Mahlangu Attorneys',N'Existing',N'Partnership',N'CPC',275000,2,N'Lebo Dlamini',N'Direct Sales',N'Gauteng',6,N'Service contract',N'In Progress','2026-10-12T10:15:00','2026-10-27T17:00:00',NULL,0,1),
    (N'DS-DEMO-0005',N'Q240122',N'Cape Manufacturing Ltd',N'Existing',N'Listed Entity',N'Rental',1250000,10,N'Ayesha Khan',N'Enterprise',N'Western Cape',8,N'Billing release',N'Completed','2026-09-15T07:45:00','2026-10-10T17:00:00','2026-10-08T14:00:00',2,1),
    (N'DS-DEMO-0006',N'Q240123',N'Midrand Medical Centre',N'New',N'CIPC Registered Entity',N'Cash',415000,3,N'Thabo Molefe',N'Direct Sales',N'Gauteng',7,N'Installation',N'Delayed','2026-10-03T11:00:00','2026-10-22T17:00:00',NULL,1,1),
    (N'DS-DEMO-0007',N'Q240124',N'Blue Crane Municipality',N'Existing',N'Public Sector',N'Lease',735000,5,N'Nomsa Khumalo',N'Government',N'Eastern Cape',4,N'Devices and addresses',N'In Progress','2026-10-18T08:00:00','2026-11-03T17:00:00',NULL,0,1),
    (N'DS-DEMO-0008',N'Q240125',N'Kopano Retail Group',N'Existing',N'Listed Entity',N'Rental',660000,4,N'Nomsa Khumalo',N'Enterprise',N'KwaZulu-Natal',2,N'Sales Manager approval',N'Waiting','2026-10-23T09:30:00','2026-11-06T17:00:00',NULL,0,1);

    /* Stage definitions are expanded for every deal up to its current stage.
       Completed process stages use realistic sample durations; the current open
       stage has no completion date and is measured dynamically by the views. */
    ;WITH StageDefinition AS
    (
        SELECT * FROM (VALUES
        (1,N'S1_CAPTURE',N'Deal capture',N'Sales',8.00),
        (2,N'S1_SM_APPROVE',N'Sales Manager approval',N'Sales Management',8.00),
        (3,N'S1_FIN_APPROVE',N'Finance approval',N'Finance',16.00),
        (4,N'S2_DEVICE_LINES',N'Devices and addresses',N'Sales',8.00),
        (5,N'S3_PLACE_SAP_ORDER',N'SAP order',N'Sales Administration',24.00),
        (6,N'S4_CONTRACT_CHECK',N'Service contract',N'Contracts',24.00),
        (7,N'S5_IMP_SCHEDULE',N'Installation',N'Implementation',48.00),
        (8,N'S6_BILLING_RELEASE',N'Billing release',N'Billing',8.00)
        ) v(StageNo,StepKey,StageName,Department,TargetHours)
    ), Expanded AS
    (
        SELECT p.ProcessID,p.CurrentStageNo,p.ProcessStatus,p.ProcessStartDate,p.ReworkCount,
               d.StageNo,d.StepKey,d.StageName,d.Department,d.TargetHours,
               DATEADD(HOUR,(d.StageNo-1)*30,p.ProcessStartDate) AS StepStartDate
        FROM dbo.DS_900_PowerBIDemoProcess p
        CROSS JOIN StageDefinition d
        WHERE p.IsDummyData=1 AND d.StageNo <= p.CurrentStageNo
    )
    INSERT dbo.DS_901_PowerBIDemoStep
    (ProcessID,StageNo,StepKey,StageName,Department,AssignedTo,StepStartDate,StepCompletedDate,
     TargetHours,StepStatus,Outcome,IsRework,ReworkReason,IsDummyData)
    SELECT ProcessID,StageNo,StepKey,StageName,Department,
           CASE Department WHEN N'Sales' THEN N'Sales Representative'
                           WHEN N'Sales Management' THEN N'Sales Manager'
                           ELSE Department + N' Team' END,
           StepStartDate,
           CASE WHEN StageNo < CurrentStageNo OR ProcessStatus=N'Completed'
                THEN DATEADD(HOUR, CASE StageNo WHEN 1 THEN 5 WHEN 2 THEN 12 WHEN 3 THEN 22 WHEN 4 THEN 7 WHEN 5 THEN 31 WHEN 6 THEN 20 WHEN 7 THEN 55 ELSE 6 END, StepStartDate)
                ELSE NULL END,
           TargetHours,
           CASE WHEN StageNo < CurrentStageNo OR ProcessStatus=N'Completed' THEN N'Completed' ELSE ProcessStatus END,
           CASE WHEN StageNo < CurrentStageNo OR ProcessStatus=N'Completed' THEN N'Completed' ELSE N'Awaiting action' END,
           CASE WHEN StageNo=CurrentStageNo AND ReworkCount>0 THEN 1 ELSE 0 END,
           CASE WHEN StageNo=CurrentStageNo AND ReworkCount>0 THEN N'Demo rework or dependency requires follow-up.' ELSE NULL END,
           1
    FROM Expanded;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

CREATE OR ALTER VIEW dbo.DS_vw_910_PowerBIProcessDashboard
AS
SELECT p.ProcessID,p.DealReference,p.QuotationNumber,p.CustomerName,p.CustomerType,p.DealType,p.PaymentOption,
       p.DealValue,p.DeviceCount,p.SalesRepresentative,p.Division,p.Region,p.CurrentStageNo,p.CurrentStage,
       p.ProcessStatus,p.ProcessStartDate,p.TargetCompletionDate,p.ProcessCompletedDate,p.ReworkCount,
       s.ProcessStepID,s.StageNo,s.StepKey,s.StageName,s.Department,s.AssignedTo,s.StepStartDate,
       s.StepCompletedDate,s.TargetHours,s.StepStatus,s.Outcome,s.IsRework,s.ReworkReason,
       CAST(DATEDIFF(MINUTE,s.StepStartDate,COALESCE(s.StepCompletedDate,SYSDATETIME()))/60.0 AS decimal(12,2)) AS StepElapsedHours,
       CAST(DATEDIFF(MINUTE,s.StepStartDate,COALESCE(s.StepCompletedDate,SYSDATETIME()))/1440.0 AS decimal(12,2)) AS StepElapsedDays,
       CAST(DATEDIFF(MINUTE,s.StepStartDate,COALESCE(s.StepCompletedDate,SYSDATETIME()))/60.0-s.TargetHours AS decimal(12,2)) AS HoursOverUnderTarget,
       CASE WHEN DATEDIFF(MINUTE,s.StepStartDate,COALESCE(s.StepCompletedDate,SYSDATETIME()))/60.0 > s.TargetHours THEN N'Outside SLA' ELSE N'Within SLA' END AS SLAStatus,
       CASE WHEN s.StepCompletedDate IS NULL AND DATEDIFF(MINUTE,s.StepStartDate,SYSDATETIME())/60.0 > s.TargetHours THEN 1 ELSE 0 END AS IsOverdueStep,
       CAST(DATEDIFF(MINUTE,p.ProcessStartDate,COALESCE(p.ProcessCompletedDate,SYSDATETIME()))/1440.0 AS decimal(12,2)) AS TotalProcessDays,
       CASE WHEN p.ProcessCompletedDate IS NOT NULL AND p.ProcessCompletedDate<=p.TargetCompletionDate THEN N'Completed on time'
            WHEN p.ProcessCompletedDate IS NOT NULL THEN N'Completed late'
            WHEN SYSDATETIME()>p.TargetCompletionDate THEN N'Overdue' ELSE N'On track' END AS ProcessHealth,
       YEAR(p.ProcessStartDate) AS StartYear,MONTH(p.ProcessStartDate) AS StartMonthNo,
       DATENAME(MONTH,p.ProcessStartDate) AS StartMonth,CONVERT(char(7),p.ProcessStartDate,120) AS StartMonthKey,
       p.IsDummyData
FROM dbo.DS_900_PowerBIDemoProcess p
JOIN dbo.DS_901_PowerBIDemoStep s ON s.ProcessID=p.ProcessID;
GO

CREATE OR ALTER VIEW dbo.DS_vw_911_PowerBIStageSummary
AS
SELECT StageNo,StageName,Department,COUNT_BIG(*) AS StageOccurrences,COUNT_BIG(DISTINCT ProcessID) AS DealsPassingStage,
       SUM(CASE WHEN StepStatus=N'Completed' THEN 1 ELSE 0 END) AS CompletedStageCount,
       SUM(CASE WHEN StepCompletedDate IS NULL THEN 1 ELSE 0 END) AS OpenStageCount,
       SUM(CASE WHEN SLAStatus=N'Outside SLA' THEN 1 ELSE 0 END) AS OutsideSLACount,
       SUM(IsOverdueStep) AS CurrentlyOverdueCount,SUM(CASE WHEN IsRework=1 THEN 1 ELSE 0 END) AS ReworkStageCount,
       CAST(AVG(StepElapsedHours) AS decimal(12,2)) AS AverageStageHours,
       CAST(AVG(TargetHours) AS decimal(12,2)) AS AverageTargetHours,
       CAST(100.0*SUM(CASE WHEN SLAStatus=N'Within SLA' THEN 1 ELSE 0 END)/NULLIF(COUNT_BIG(*),0) AS decimal(6,2)) AS SLAPercentage
FROM dbo.DS_vw_910_PowerBIProcessDashboard
GROUP BY StageNo,StageName,Department;
GO

CREATE OR ALTER VIEW dbo.DS_vw_912_PowerBIDealSummary
AS
SELECT p.ProcessID,p.DealReference,p.QuotationNumber,p.CustomerName,p.CustomerType,p.DealType,p.PaymentOption,
       p.DealValue,p.DeviceCount,p.SalesRepresentative,p.Division,p.Region,p.CurrentStageNo,p.CurrentStage,
       p.ProcessStatus,p.ProcessStartDate,p.TargetCompletionDate,p.ProcessCompletedDate,p.ReworkCount,
       COUNT(s.ProcessStepID) AS StageOccurrenceCount,
       SUM(CASE WHEN s.StepCompletedDate IS NOT NULL THEN 1 ELSE 0 END) AS CompletedStageCount,
       SUM(CASE WHEN s.StepCompletedDate IS NULL THEN 1 ELSE 0 END) AS OpenStageCount,
       SUM(CASE WHEN s.IsRework=1 THEN 1 ELSE 0 END) AS ReworkStageCount,
       CAST(DATEDIFF(MINUTE,p.ProcessStartDate,COALESCE(p.ProcessCompletedDate,SYSDATETIME()))/1440.0 AS decimal(12,2)) AS TotalProcessDays,
       CAST(100.0*p.CurrentStageNo/8.0 AS decimal(6,2)) AS ProcessProgressPercentage,
       CASE WHEN p.ProcessCompletedDate IS NOT NULL AND p.ProcessCompletedDate<=p.TargetCompletionDate THEN N'Completed on time'
            WHEN p.ProcessCompletedDate IS NOT NULL THEN N'Completed late'
            WHEN SYSDATETIME()>p.TargetCompletionDate THEN N'Overdue' ELSE N'On track' END AS ProcessHealth,
       YEAR(p.ProcessStartDate) AS StartYear,MONTH(p.ProcessStartDate) AS StartMonthNo,
       DATENAME(MONTH,p.ProcessStartDate) AS StartMonth,CONVERT(char(7),p.ProcessStartDate,120) AS StartMonthKey,p.IsDummyData
FROM dbo.DS_900_PowerBIDemoProcess p
LEFT JOIN dbo.DS_901_PowerBIDemoStep s ON s.ProcessID=p.ProcessID
GROUP BY p.ProcessID,p.DealReference,p.QuotationNumber,p.CustomerName,p.CustomerType,p.DealType,p.PaymentOption,
         p.DealValue,p.DeviceCount,p.SalesRepresentative,p.Division,p.Region,p.CurrentStageNo,p.CurrentStage,
         p.ProcessStatus,p.ProcessStartDate,p.TargetCompletionDate,p.ProcessCompletedDate,p.ReworkCount,p.IsDummyData;
GO

SELECT * FROM dbo.DS_vw_912_PowerBIDealSummary ORDER BY ProcessStartDate DESC;
SELECT * FROM dbo.DS_vw_911_PowerBIStageSummary ORDER BY StageNo;
SELECT * FROM dbo.DS_vw_910_PowerBIProcessDashboard ORDER BY ProcessID,StageNo;
GO
