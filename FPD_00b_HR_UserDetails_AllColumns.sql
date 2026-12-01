/* =====================================================================================
   FPD_00b  |  RUN ON: az-san-data-hr
   Adds ALL User_Details columns to dbo.FPD_HR_vw_UserDetails (Manager + SAP NUMBER added).
   Existing columns/names unchanged, so the FPD_01 link keeps working.
   ===================================================================================== */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER VIEW dbo.FPD_HR_vw_UserDetails
AS
SELECT [Name]          = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Name]))), N'')         AS nvarchar(200)),
       [Login]         = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Login]))), N'')        AS nvarchar(200)),
       [Email]         = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Email]))), N'')        AS nvarchar(200)),
       [Department]    = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Department]))), N'')   AS nvarchar(200)),
       [ManName]       = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Man Name]))), N'')     AS nvarchar(200)),
       [JobTitle]      = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Job_Title]))), N'')    AS nvarchar(200)),
       [StaffNumber]   = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[Staff Number]))), N'') AS nvarchar(50)),
       [Status]        = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[Status]))), N'')       AS nvarchar(50)),
       [EffectiveDate] = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(30),  u.[Effective Date], 121))), N'') AS nvarchar(30)),
       [Manager]       = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(200), u.[Manager]))), N'')      AS nvarchar(200)),
       [SAPNumber]     = CAST(NULLIF(LTRIM(RTRIM(CONVERT(nvarchar(50),  u.[SAP NUMBER]))), N'')   AS nvarchar(50))
FROM dbo.User_Details AS u;
GO
GRANT SELECT ON dbo.FPD_HR_vw_UserDetails TO FPD_HR_Reader;
GO
SELECT Users = COUNT(*), WithDept = COUNT([Department]), WithManager = COUNT([Manager]), WithSAP = COUNT([SAPNumber])
FROM dbo.FPD_HR_vw_UserDetails;
GO
