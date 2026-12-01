/* =====================================================================
   SCR v3 - Workflow test data  |  run in ProcessDB
   Simulates SCR_WF_001_LogStep (one EXEC per Log Step) for every route.
   Test rows use LFInstanceID TEST-9001..TEST-9004 (cleanup block at end).
   ===================================================================== */
SET NOCOUNT ON;
IF DB_NAME() <> N'ProcessDB'
BEGIN
    DECLARE @msg NVARCHAR(200) = N'Connected to ' + DB_NAME() + N'. Connect SSMS to ProcessDB and run again.';
    RAISERROR(@msg, 16, 1);
    SET NOEXEC ON;
END;
PRINT N'Connected to database: ' + DB_NAME();
GO
/* Clean any previous test run */
DECLARE @t TABLE (RequestID INT);
INSERT @t SELECT RequestID FROM dbo.SCR_001_Request WHERE LFInstanceID LIKE N'TEST-90%';
DELETE dbo.SCR_005_HoursLog    WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_003_Comment     WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_002_StepHistory WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_001_Request     WHERE RequestID IN (SELECT RequestID FROM @t);
GO

/* ---------------------------------------------------------------------
   SCENARIO 1 - NEW route, full path to CLOSED, hours within tolerance
   User > Manager > Consulting > ECM > EXCO > Build > UAT > Sign-off
   --------------------------------------------------------------------- */
DECLARE @i NVARCHAR(50) = N'TEST-9001';
-- 1 SUBMIT   SCR_Last_Action = 'SUBMIT|Submitted|Thabo Mokoena'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUBMIT', @ActionTaken=N'Submitted', @ActionBy=N'Thabo Mokoena', @NextStage='MGR',
     @RequestType=N'New process', @RouteCode='NEW', @BRDRequired=N'',
     @RequestorName=N'Thabo Mokoena', @RequestorEmail=N'thabo.mokoena@test.local', @Department=N'Finance',
     @LineManager=N'Lerato Nkosi', @ManagerLogin=N'KDZA\lnkosi', @DateRequested=N'2026-11-02',
     @ProcessName=N'Supplier Onboarding', @ChangeType=N'New form', @Priority=N'High', @ExpectedDate=N'2026-12-15',
     @BusinessJustification=N'Manual onboarding takes 5 days and loses documents.',
     @RequestDescription=N'Digital supplier onboarding with BEE and bank-letter uploads.',
     @ImpactIfNotDone=N'Audit findings on supplier vetting continue.',
     @NewComment=N'Please prioritise before year end.';
-- 2 MGR      'MGR|Approved|Lerato Nkosi'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='MGR', @ActionTaken=N'Approved', @ActionBy=N'Lerato Nkosi', @NextStage='CONSULT',
     @ManagerDecision=N'Approved', @ManagerDecisionDate=N'2026-11-03', @NewComment=N'Approved - budget available.';
-- 3 CONSULT  'CONSULT|BRD complete|Sipho Dlamini'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='CONSULT', @ActionTaken=N'BRD complete', @ActionBy=N'Sipho Dlamini', @NextStage='SUP',
     @Consultant=N'Sipho Dlamini', @BRDDate=N'2026-11-07', @BRDRef=N'BRD-2026-041', @BRDVersion=N'1.0',
     @BRDSummary=N'4 steps, 2 approvals, SQL write-back to vendor table.', @ConsultHours=N'6', @ConsultDecision=N'BRD complete';
-- 4 SUP      'SUP|Recommend for approval|Nobuhle Dube'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUP', @ActionTaken=N'Recommend for approval', @ActionBy=N'Nobuhle Dube', @NextStage='EXCO',
     @ECMSupervisor=N'Nobuhle Dube', @SupervisorReviewDate=N'2026-11-09', @InScope=N'Yes', @Feasible=N'Yes', @RiskLevel=N'Medium',
     @HoursQuoted=N'20', @TargetDate=N'2026-12-10', @Developer=N'Kagiso Molefe', @DeveloperLogin=N'KDZA\kmolefe',
     @SupervisorNotes=N'Reuse vendor lookup from PI process.', @SupervisorDecision=N'Recommend for approval';
-- 5 EXCO     'EXCO|Approved|Pieter van Wyk'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='EXCO', @ActionTaken=N'Approved', @ActionBy=N'Pieter van Wyk', @NextStage='BUILD',
     @ApprovalBody='EXCO', @ApproverName=N'Pieter van Wyk', @ApprovalDate=N'2026-11-12', @ApprovalDecision=N'Approved', @ApprovalReason=N'Strategic priority.';
-- 6a BUILD   'BUILD|Log hours|Kagiso Molefe'  (stays in BUILD)
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='BUILD', @ActionTaken=N'Log hours', @ActionBy=N'Kagiso Molefe', @NextStage='BUILD',
     @WorkStartDate=N'2026-11-13';
EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID=@i, @LoggedBy=N'Kagiso Molefe',
     @HoursJson=N'[{"d":"2026-11-13","h":6,"a":"Development","c":"Form layout"},{"d":"2026-11-16","h":5,"a":"Development","c":"Workflow + SQL"}]';
-- 6b BUILD   'BUILD|Build complete|Kagiso Molefe'  (full JSON resent - proc replaces rows)
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='BUILD', @ActionTaken=N'Build complete', @ActionBy=N'Kagiso Molefe', @NextStage='UAT',
     @WorkCompletionDate=N'2026-11-20', @HoursTarget=N'Within tolerance', @VarianceReason=N'Extra vendor validation rule.',
     @DocumentTypes=N'BEE Certificate, Bank Letter, Tax Clearance', @WorkDone=N'Form, workflow, SQL write-back built.',
     @TestingPerformed=N'Unit test, Integration test', @BuildResult=N'Ready for UAT';
EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID=@i, @LoggedBy=N'Kagiso Molefe',
     @HoursJson=N'[{"d":"2026-11-13","h":6,"a":"Development","c":"Form layout"},{"d":"2026-11-16","h":5,"a":"Development","c":"Workflow + SQL"},{"d":"2026-11-19","h":7,"a":"Development","c":"Validation"},{"d":"2026-11-20","h":3.5,"a":"Testing","c":"Unit tests"}]';
-- 7 UAT      'UAT|Passed|Thabo Mokoena'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='UAT', @ActionTaken=N'Passed', @ActionBy=N'Thabo Mokoena', @NextStage='SIGNOFF',
     @UATBy=N'Thabo Mokoena', @UATDate=N'2026-11-24', @UATResult=N'Passed', @UATNotes=N'All 12 test cases passed.';
-- 8 SIGNOFF  'SIGNOFF|Signed off|Lerato Nkosi'
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SIGNOFF', @ActionTaken=N'Signed off', @ActionBy=N'Lerato Nkosi', @NextStage='CLOSED',
     @SignoffBy=N'Lerato Nkosi', @SignoffDate=N'2026-11-26', @Satisfaction=N'5', @SignoffDecision=N'Signed off', @NewComment=N'Great work, thank you.';
GO

/* ---------------------------------------------------------------------
   SCENARIO 2 - CHANGE_BRD route, still in BUILD, hours OVER target
   User > Consulting > ECM > GM > Build
   --------------------------------------------------------------------- */
DECLARE @i NVARCHAR(50) = N'TEST-9002';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUBMIT', @ActionTaken=N'Submitted', @ActionBy=N'Ayesha Patel', @NextStage='CONSULT',
     @RequestType=N'Change to existing process', @RouteCode='CHANGE_BRD', @BRDRequired=N'Yes',
     @RequestorName=N'Ayesha Patel', @RequestorEmail=N'ayesha.patel@test.local', @Department=N'Sales',
     @LineManager=N'Johan Botha', @ManagerLogin=N'KDZA\jbotha', @DateRequested=N'2026-11-05',
     @ProcessName=N'Direct Sales', @ChangeType=N'Other', @ChangeTypeOther=N'Add credit-limit check', @Priority=N'Medium',
     @ExpectedDate=N'',                                   -- blank date -> NULL (edge case)
     @BusinessJustification=N'Deals approved above customer credit limit.',
     @RequestDescription=N'Add credit-position step before finance approval.',
     @ImpactIfNotDone=N'Bad-debt risk.';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='CONSULT', @ActionTaken=N'BRD complete', @ActionBy=N'Sipho Dlamini', @NextStage='SUP',
     @Consultant=N'Sipho Dlamini', @BRDDate=N'2026-11-10', @BRDRef=N'BRD-2026-044', @BRDVersion=N'1.1', @ConsultHours=N'3.5', @ConsultDecision=N'BRD complete';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUP', @ActionTaken=N'Recommend for approval', @ActionBy=N'Nobuhle Dube', @NextStage='GM',
     @ECMSupervisor=N'Nobuhle Dube', @SupervisorReviewDate=N'2026-11-11', @InScope=N'Yes', @Feasible=N'Yes', @RiskLevel=N'Low',
     @HoursQuoted=N'8', @TargetDate=N'2026-11-25', @Developer=N'Kagiso Molefe', @DeveloperLogin=N'KDZA\kmolefe', @SupervisorDecision=N'Recommend for approval';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='GM', @ActionTaken=N'Approved', @ActionBy=N'Johan Botha', @NextStage='BUILD',
     @ApprovalBody='GM', @ApproverName=N'Johan Botha', @ApprovalDate=N'2026-11-12', @ApprovalDecision=N'Approved';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='BUILD', @ActionTaken=N'Log hours', @ActionBy=N'Kagiso Molefe', @NextStage='BUILD',
     @WorkStartDate=N'2026-11-13', @NewComment=N'Credit API slower than expected.';
EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID=@i, @LoggedBy=N'Kagiso Molefe',
     @HoursJson=N'[{"d":"2026-11-13","h":4,"a":"Development","c":"Credit lookup"},{"d":"17/11/2026","h":4,"a":"Development","c":"API rework (dd/MM/yyyy date)"},{"d":"2026-11-18","h":2,"a":"Testing","c":"Retest"},{"d":"2026-11-18","h":0,"a":"Admin","c":"zero row - must be skipped"}]';
GO

/* ---------------------------------------------------------------------
   SCENARIO 3 - CHANGE route (no BRD), rejected by GM
   User > ECM > GM > REJECTED
   --------------------------------------------------------------------- */
DECLARE @i NVARCHAR(50) = N'TEST-9003';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUBMIT', @ActionTaken=N'Submitted', @ActionBy=N'Mpho Sithole', @NextStage='SUP',
     @RequestType=N'Change to existing process', @RouteCode='CHANGE', @BRDRequired=N'No',
     @RequestorName=N'Mpho Sithole', @Department=N'HR', @DateRequested=N'2026-11-18',
     @ProcessName=N'Leave Request', @ChangeType=N'Field change', @Priority=N'Low',
     @RequestDescription=N'Add "Study leave" option.';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='SUP', @ActionTaken=N'Recommend for approval', @ActionBy=N'Nobuhle Dube', @NextStage='GM',
     @ECMSupervisor=N'Nobuhle Dube', @InScope=N'Yes', @Feasible=N'Yes', @RiskLevel=N'Low', @HoursQuoted=N'2', @TargetDate=N'2026-11-28',
     @SupervisorDecision=N'Recommend for approval';
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=@i, @CompletedStage='GM', @ActionTaken=N'Rejected', @ActionBy=N'Johan Botha', @NextStage='REJECTED',
     @ApprovalBody='GM', @ApproverName=N'Johan Botha', @ApprovalDate=N'2026-11-20', @ApprovalDecision=N'Rejected',
     @ApprovalReason=N'Covered by new HR policy - not required.', @NewComment=N'Rejected - see reason.';
GO

/* ---------------------------------------------------------------------
   SCENARIO 4 - Edge cases: empty Last_Action tokens, invalid values, bad JSON
   --------------------------------------------------------------------- */
EXEC dbo.SCR_sp_001_UpsertRequest @LFInstanceID=N'TEST-9004', @CompletedStage='', @ActionTaken=N'', @ActionBy=N'', @NextStage='MGR',
     @RequestType=N'New process', @RouteCode='NEW', @RequestorName=N'O''Brien Test',   -- apostrophe in name
     @DateRequested=N'not a date', @HoursQuoted=N'abc', @Satisfaction=N'',               -- invalid -> NULL, no error
     @NewComment=N'   ';                                                                -- whitespace -> no comment row
EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID=N'TEST-9004',    @HoursJson=N'this is not json';  -- quiet exit
EXEC dbo.SCR_sp_002_SaveHoursLog @LFInstanceID=N'TEST-UNKNOWN', @HoursJson=N'[]';               -- unknown instance, quiet exit
GO

/* ---------------------------------------------------------------------
   CHECK RESULTS
   --------------------------------------------------------------------- */
SELECT LFInstanceID, RequestRef, RouteCode, CurrentStage, StatusText, HoursQuoted, HoursUsed, HoursTarget, HoursTargetMet, DateTarget, ClosedOn
FROM dbo.SCR_vw_001_RequestHours WHERE LFInstanceID LIKE N'TEST-90%' ORDER BY LFInstanceID;

SELECT r.LFInstanceID, COUNT(DISTINCT h.StepHistoryID) AS StepRows, COUNT(DISTINCT c.CommentID) AS CommentRows, COUNT(DISTINCT l.HoursLogID) AS HoursRows
FROM dbo.SCR_001_Request r
LEFT JOIN dbo.SCR_002_StepHistory h ON h.RequestID = r.RequestID
LEFT JOIN dbo.SCR_003_Comment     c ON c.RequestID = r.RequestID
LEFT JOIN dbo.SCR_005_HoursLog    l ON l.RequestID = r.RequestID
WHERE r.LFInstanceID LIKE N'TEST-90%' GROUP BY r.LFInstanceID ORDER BY r.LFInstanceID;

SELECT d.RequestRef, d.StageCode, d.ActionTaken, d.ActionBy, d.NextStage, d.ActionOn
FROM dbo.SCR_vw_002_StepDurations d JOIN dbo.SCR_001_Request r ON r.RequestID = d.RequestID
WHERE r.LFInstanceID LIKE N'TEST-90%' ORDER BY d.RequestRef, d.ActionOn, d.StepHistoryID;

SELECT v.RequestRef, v.StageCode, v.CommentBy, v.CommentText
FROM dbo.SCR_vw_003_Comments v JOIN dbo.SCR_001_Request r ON r.RequestID = v.RequestID
WHERE r.LFInstanceID LIKE N'TEST-90%' ORDER BY v.RequestRef, v.CommentOn;

SELECT v.RequestRef, v.RowNo, v.WorkDate, v.Hours, v.Activity, v.LoggedBy
FROM dbo.SCR_vw_004_HoursLog v JOIN dbo.SCR_001_Request r ON r.RequestID = v.RequestID
WHERE r.LFInstanceID LIKE N'TEST-90%' ORDER BY v.RequestRef, v.RowNo;
GO

/* ---------------------------------------------------------------------
   CLEANUP - un-comment and run when finished
   ---------------------------------------------------------------------
DECLARE @t TABLE (RequestID INT);
INSERT @t SELECT RequestID FROM dbo.SCR_001_Request WHERE LFInstanceID LIKE N'TEST-90%';
DELETE dbo.SCR_005_HoursLog    WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_003_Comment     WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_002_StepHistory WHERE RequestID IN (SELECT RequestID FROM @t);
DELETE dbo.SCR_001_Request     WHERE RequestID IN (SELECT RequestID FROM @t);
*/
GO
SET NOEXEC OFF;
GO
