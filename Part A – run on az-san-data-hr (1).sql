/* =====================================================================================
   FPD - PART A  |  Run ONCE on database  [az-san-data-hr]   (Azure SQL Database)
   -------------------------------------------------------------------------------------
   Azure SQL Database cannot use 3-part names (error 40515), so the statement database
   reads User_Details through Elastic Query. This script creates:
     1. dbo.FPD_vw_HR_UserDetails   - fixed-type view over User_Details (all nvarchar)
     2. fpd_hr_reader               - contained read-only user used by the remote link
   Before running: replace  eT$3--Z6YF!B6Pq1ZIzC3$1B  (use the same value in Part B).
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID(N'dbo.User_Details') IS NULL
    THROW 50010, N'dbo.User_Details not found - make sure SSMS is connected to [az-san-data-hr].', 1;
GO

/* 1. Fixed-type view - the external table in Part B matches these types exactly */
CREATE OR ALTER VIEW dbo.FPD_vw_HR_UserDetails
AS
SELECT
    [Name]          = CONVERT(nvarchar(255), LTRIM(RTRIM(CONVERT(nvarchar(255), [Name])))),
    [Login]         = CONVERT(nvarchar(255), [Login]),
    [Department]    = CONVERT(nvarchar(255), LTRIM(RTRIM(CONVERT(nvarchar(255), [Department])))),
    [Manager]       = CONVERT(nvarchar(255), [Manager]),
    [Job_Title]     = CONVERT(nvarchar(255), [Job_Title]),
    [Man Name]      = CONVERT(nvarchar(255), [Man Name]),
    [Staff Number]  = CONVERT(nvarchar(100), [Staff Number]),
    [SAP NUMBER]    = CONVERT(nvarchar(100), [SAP NUMBER]),
    [Status]        = CONVERT(nvarchar(100), [Status]),
    [Effective Date]= CONVERT(nvarchar(30),  [Effective Date], 121),
    [Email]         = CONVERT(nvarchar(255), [Email])
FROM dbo.User_Details;
GO

/* 2. Read-only contained user for the remote link */
IF USER_ID(N'fpd_hr_reader') IS NOT NULL
    ALTER USER [fpd_hr_reader] WITH PASSWORD = N'eT$3--Z6YF!B6Pq1ZIzC3$1B';   -- re-run safe: keeps Part B in sync
IF USER_ID(N'fpd_hr_reader') IS NULL
    CREATE USER [fpd_hr_reader] WITH PASSWORD = N'eT$3--Z6YF!B6Pq1ZIzC3$1B';
GO
GRANT SELECT ON dbo.FPD_vw_HR_UserDetails TO [fpd_hr_reader];
GO

/* Test */
SELECT TOP (5) PartA_Test = 'OK', * FROM dbo.FPD_vw_HR_UserDetails;
GO
