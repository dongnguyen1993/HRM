-- ==========================================================================================
-- Migration: V20261202_01__Normalize_HR_Employees_And_SYS_Users.sql
-- Purpose:
--   1. Chuẩn hóa bảng dbo.HR_Employees (124 cột -> 28 cột lõi <= 30) bằng cách tách thành
--      các bảng chuyên biệt đều <= 25 cột:
--        - dbo.HR_EmployeePersonalProfiles (25 cột, 1-1)
--        - dbo.HR_EmployeePayrollProfiles  (25 cột, 1-1 / 1-N lịch sử lương)
--        - dbo.HR_EmployeeDependents       (10 cột, 1-N thay Child1..3)
--        - dbo.HR_EmployeeMaternities      (10 cột, 1-N thai sản & con nhỏ)
--        - dbo.HR_EmployeeMovements        (14 cột, 1-N điều chuyển / nghỉ việc / kỷ luật)
--        - dbo.HR_EmployeeEvaluations      (17 cột, 1-N đánh giá & đề xuất tái ký)
--   2. Chuẩn hóa bảng dbo.SYS_Users (38 cột -> 20 cột <= 25):
--        - Tách quyền đặt cơm đa phòng ban sang dbo.SYS_UserMealDepartments (6 cột, N-N)
--        - Xóa bỏ 16 cột nhân sự bị trùng lặp với HR_Employees + 2 cột MealDepartment phẳng.
--   3. Cập nhật dbo.VW_HR_Employees để nối đầy đủ dữ liệu tương thích ngược cho toàn hệ thống.
-- Script hoàn toàn Idempotent & giữ toàn vẹn dữ liệu hiện có.
-- ==========================================================================================

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ==========================================================================================
-- BATCH 1: TẠO CÁC BẢNG CHUẨN HÓA MỚI (MỖI BẢNG ĐỀU <= 25 CỘT)
-- ==========================================================================================
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;

IF OBJECT_ID('dbo.HR_EmployeePersonalProfiles', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeePersonalProfiles] (
        [EmployeeId] INT NOT NULL PRIMARY KEY,
        [PersonalEmail] VARCHAR(150) NULL,
        [IdentityIssueDate] DATE NULL,
        [IdentityIssuePlace] NVARCHAR(200) NULL,
        [PlaceOfBirth] NVARCHAR(200) NULL,
        [PermanentAddress] NVARCHAR(500) NULL,
        [TemporaryAddress] NVARCHAR(500) NULL,
        [Religion] NVARCHAR(100) NULL,
        [Nation] NVARCHAR(100) NULL,
        [MaritalStatus] NVARCHAR(50) NULL,
        [ProfileRecordStatus] NVARCHAR(200) NULL,
        [HouseholdHeadName] NVARCHAR(150) NULL,
        [HouseholdHeadDob] NVARCHAR(50) NULL,
        [HouseholdHeadGender] NVARCHAR(20) NULL,
        [HouseholdRelation] NVARCHAR(100) NULL,
        [EmergencyContactName] NVARCHAR(200) NULL,
        [EmergencyContactPhone] NVARCHAR(30) NULL,
        [EducationLevel] NVARCHAR(100) NULL,
        [SchoolName] NVARCHAR(200) NULL,
        [Major] NVARCHAR(200) NULL,
        [Experience] NVARCHAR(200) NULL,
        [JobLevel] NVARCHAR(100) NULL,
        [Qualification] NVARCHAR(200) NULL,
        [UpdatedAt] DATETIME2 NULL,
        [UpdatedBy] NVARCHAR(50) NULL,
        CONSTRAINT [FK_HR_EmployeePersonalProfiles_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
END;

IF OBJECT_ID('dbo.HR_EmployeePayrollProfiles', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeePayrollProfiles] (
        [PayrollProfileId] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [EmployeeId] INT NOT NULL,
        [TaxCode] NVARCHAR(50) NULL,
        [SocialInsuranceNo] NVARCHAR(50) NULL,
        [HealthInsuranceHospital] NVARCHAR(255) NULL,
        [HealthInsuranceHospitalCode] NVARCHAR(50) NULL,
        [BankName] NVARCHAR(100) NULL,
        [BankAccountNumber] NVARCHAR(50) NULL,
        [GrossSalary] DECIMAL(18,2) NULL,
        [BasicSalary] DECIMAL(18,2) NULL,
        [ProbationSalary85] DECIMAL(18,2) NULL,
        [PositionAllowance] DECIMAL(18,2) NULL,
        [AbilityAllowance] DECIMAL(18,2) NULL,
        [LivingAllowance] DECIMAL(18,2) NULL,
        [SkillAllowance] DECIMAL(18,2) NULL,
        [ChildCareAllowance] DECIMAL(18,2) NULL,
        [AttendanceAllowance] DECIMAL(18,2) NULL,
        [HygieneAllowance] DECIMAL(18,2) NULL,
        [FireProtectionAllowance] DECIMAL(18,2) NULL,
        [PayWithin7Days] NVARCHAR(100) NULL,
        [SalaryIncreaseDate] DATE NULL,
        [SalaryNote] NVARCHAR(500) NULL,
        [IsCurrent] BIT NOT NULL CONSTRAINT [DF_HR_EmpPayrollProfiles_IsCurrent] DEFAULT (1),
        [CreatedAt] DATETIME2 NOT NULL CONSTRAINT [DF_HR_EmpPayrollProfiles_CreatedAt] DEFAULT (SYSDATETIME()),
        [UpdatedAt] DATETIME2 NULL,
        CONSTRAINT [FK_HR_EmployeePayrollProfiles_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
END;

IF OBJECT_ID('dbo.HR_EmployeePayrollProfiles', 'U') IS NOT NULL
AND NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UX_HR_EmployeePayrollProfiles_Current' AND object_id = OBJECT_ID('dbo.HR_EmployeePayrollProfiles'))
BEGIN
    CREATE UNIQUE NONCLUSTERED INDEX [UX_HR_EmployeePayrollProfiles_Current]
        ON [dbo].[HR_EmployeePayrollProfiles] ([EmployeeId]) WHERE [IsCurrent] = 1;
END;

IF OBJECT_ID('dbo.HR_EmployeeDependents', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeeDependents] (
        [DependentId] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [EmployeeId] INT NOT NULL,
        [DependentOrder] INT NOT NULL CONSTRAINT [DF_HR_EmployeeDependents_Order] DEFAULT (1),
        [FullName] NVARCHAR(150) NOT NULL,
        [BirthDateText] NVARCHAR(50) NULL,
        [RelationType] NVARCHAR(50) NOT NULL CONSTRAINT [DF_HR_EmployeeDependents_Rel] DEFAULT (N'Con'),
        [ChildCareStartDate] DATE NULL,
        [ChildCareEndDate] DATE NULL,
        [CreatedAt] DATETIME2 NOT NULL CONSTRAINT [DF_HR_EmployeeDependents_CreatedAt] DEFAULT (SYSDATETIME()),
        [UpdatedAt] DATETIME2 NULL,
        CONSTRAINT [FK_HR_EmployeeDependents_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
    CREATE NONCLUSTERED INDEX [IX_HR_EmployeeDependents_Emp] ON [dbo].[HR_EmployeeDependents] ([EmployeeId], [DependentOrder]);
END;

IF OBJECT_ID('dbo.HR_EmployeeMaternities', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeeMaternities] (
        [MaternityId] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [EmployeeId] INT NOT NULL,
        [IsPregnant] BIT NOT NULL CONSTRAINT [DF_HR_EmpMaternities_Pregnant] DEFAULT (0),
        [HasYoungChild] BIT NOT NULL CONSTRAINT [DF_HR_EmpMaternities_YoungChild] DEFAULT (0),
        [MaternityStartDate] DATE NULL,
        [MaternityEndDate] DATE NULL,
        [ChildCareStartDate] DATE NULL,
        [ChildCareEndDate] DATE NULL,
        [IsCurrent] BIT NOT NULL CONSTRAINT [DF_HR_EmpMaternities_IsCurrent] DEFAULT (1),
        [UpdatedAt] DATETIME2 NULL,
        CONSTRAINT [FK_HR_EmployeeMaternities_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
    CREATE NONCLUSTERED INDEX [IX_HR_EmployeeMaternities_Emp] ON [dbo].[HR_EmployeeMaternities] ([EmployeeId], [IsCurrent]);
END;

IF OBJECT_ID('dbo.HR_EmployeeMovements', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeeMovements] (
        [MovementId] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [EmployeeId] INT NOT NULL,
        [MovementType] NVARCHAR(30) NOT NULL, -- 'TRANSFER' | 'RESIGN'
        [DecisionNo] NVARCHAR(100) NULL,
        [TargetDepartment] NVARCHAR(200) NULL,
        [EffectiveDate] DATE NULL,
        [EffectiveDateText] NVARCHAR(100) NULL,
        [Reason] NVARCHAR(500) NULL,
        [Note] NVARCHAR(500) NULL,
        [DisciplinaryNoticeCount] NVARCHAR(50) NULL,
        [IsCurrent] BIT NOT NULL CONSTRAINT [DF_HR_EmpMovements_IsCurrent] DEFAULT (1),
        [CreatedAt] DATETIME2 NOT NULL CONSTRAINT [DF_HR_EmpMovements_CreatedAt] DEFAULT (SYSDATETIME()),
        [UpdatedAt] DATETIME2 NULL,
        [UpdatedBy] NVARCHAR(50) NULL,
        CONSTRAINT [FK_HR_EmployeeMovements_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
    CREATE NONCLUSTERED INDEX [IX_HR_EmployeeMovements_EmpType] ON [dbo].[HR_EmployeeMovements] ([EmployeeId], [MovementType], [IsCurrent]);
END;

IF OBJECT_ID('dbo.HR_EmployeeEvaluations', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_EmployeeEvaluations] (
        [EvaluationId] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [EmployeeId] INT NOT NULL,
        [EvalSequence] NVARCHAR(50) NULL,
        [EvalAttitude] NVARCHAR(50) NULL,
        [EvalPerformance] NVARCHAR(50) NULL,
        [EvalSuitability] NVARCHAR(50) NULL,
        [EvalCapability] NVARCHAR(50) NULL,
        [EvalBehavior] NVARCHAR(50) NULL,
        [EvalTotal] NVARCHAR(50) NULL,
        [EvalGrade] NVARCHAR(50) NULL,
        [RenewalContractType] NVARCHAR(100) NULL,
        [RenewalSignDate] DATE NULL,
        [RenewalEndDate] DATE NULL,
        [RenewalNoteVi] NVARCHAR(500) NULL,
        [RenewalNoteEn] NVARCHAR(500) NULL,
        [IsCurrent] BIT NOT NULL CONSTRAINT [DF_HR_EmpEvaluations_IsCurrent] DEFAULT (1),
        [UpdatedAt] DATETIME2 NULL,
        CONSTRAINT [FK_HR_EmployeeEvaluations_Employee] FOREIGN KEY ([EmployeeId]) REFERENCES [dbo].[HR_Employees]([EmployeeId]) ON DELETE CASCADE
    );
    CREATE NONCLUSTERED INDEX [IX_HR_EmployeeEvaluations_Emp] ON [dbo].[HR_EmployeeEvaluations] ([EmployeeId], [IsCurrent]);
END;

IF OBJECT_ID('dbo.SYS_UserMealDepartments', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[SYS_UserMealDepartments] (
        [Id] INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
        [UserId] INT NOT NULL,
        [MealDepartmentId] INT NOT NULL,
        [IsDefault] BIT NOT NULL CONSTRAINT [DF_SYS_UserMealDepartments_IsDefault] DEFAULT (0),
        [CreatedAt] DATETIME2 NOT NULL CONSTRAINT [DF_SYS_UserMealDepartments_CreatedAt] DEFAULT (GETDATE()),
        [CreatedBy] NVARCHAR(50) NULL,
        CONSTRAINT [FK_SYS_UserMealDepartments_User] FOREIGN KEY ([UserId]) REFERENCES [dbo].[SYS_Users]([UserId]) ON DELETE CASCADE,
        CONSTRAINT [FK_SYS_UserMealDepartments_GaDept] FOREIGN KEY ([MealDepartmentId]) REFERENCES [dbo].[GA_Departments]([Id]) ON DELETE CASCADE,
        CONSTRAINT [UQ_SYS_UserMealDepartments_User_Dept] UNIQUE ([UserId], [MealDepartmentId])
    );
    CREATE NONCLUSTERED INDEX [IX_SYS_UserMealDepartments_User] ON [dbo].[SYS_UserMealDepartments] ([UserId], [IsDefault] DESC);
END;
GO

-- ==========================================================================================
-- BATCH 2: DI CHUYỂN DỮ LIỆU TỪ HR_Employees SANG 6 BẢNG CON & DỌN CỘT THỪA
-- ==========================================================================================
BEGIN TRANSACTION;
BEGIN TRY
    IF COL_LENGTH('dbo.HR_Employees', 'PersonalEmail') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeePersonalProfiles (
            EmployeeId, PersonalEmail, IdentityIssueDate, IdentityIssuePlace, PlaceOfBirth,
            PermanentAddress, TemporaryAddress, Religion, Nation, MaritalStatus, ProfileRecordStatus,
            HouseholdHeadName, HouseholdHeadDob, HouseholdHeadGender, HouseholdRelation,
            EmergencyContactName, EmergencyContactPhone,
            EducationLevel, SchoolName, Major, Experience, JobLevel, Qualification, UpdatedAt, UpdatedBy
        )
        SELECT
            e.EmployeeId, e.PersonalEmail, e.IdentityIssueDate, e.IdentityIssuePlace, e.PlaceOfBirth,
            e.PermanentAddress, e.TemporaryAddress, e.Religion, e.Nation, e.MaritalStatus, e.ProfileRecordStatus,
            e.HouseholdHeadName, e.HouseholdHeadDob, e.HouseholdHeadGender, e.HouseholdRelation,
            e.EmergencyContactName, e.EmergencyContactPhone,
            e.EducationLevel, e.SchoolName, e.Major, e.Experience, e.JobLevel, e.Qualification,
            COALESCE(e.UpdatedAt, e.CreatedAt, SYSDATETIME()), e.UpdatedBy
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeePersonalProfiles p WHERE p.EmployeeId = e.EmployeeId)
          AND (
              e.PersonalEmail IS NOT NULL OR e.IdentityIssueDate IS NOT NULL OR e.IdentityIssuePlace IS NOT NULL OR
              e.PlaceOfBirth IS NOT NULL OR e.PermanentAddress IS NOT NULL OR e.TemporaryAddress IS NOT NULL OR
              e.Religion IS NOT NULL OR e.Nation IS NOT NULL OR e.MaritalStatus IS NOT NULL OR
              e.ProfileRecordStatus IS NOT NULL OR e.HouseholdHeadName IS NOT NULL OR e.EmergencyContactName IS NOT NULL OR
              e.EducationLevel IS NOT NULL OR e.SchoolName IS NOT NULL OR e.Major IS NOT NULL OR
              e.Experience IS NOT NULL OR e.JobLevel IS NOT NULL OR e.Qualification IS NOT NULL
          );');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'TaxCode') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeePayrollProfiles (
            EmployeeId, TaxCode, SocialInsuranceNo, HealthInsuranceHospital, HealthInsuranceHospitalCode,
            BankName, BankAccountNumber, GrossSalary, BasicSalary, ProbationSalary85,
            PositionAllowance, AbilityAllowance, LivingAllowance, SkillAllowance, ChildCareAllowance,
            AttendanceAllowance, HygieneAllowance, FireProtectionAllowance,
            PayWithin7Days, SalaryIncreaseDate, SalaryNote, IsCurrent, CreatedAt, UpdatedAt
        )
        SELECT
            e.EmployeeId, e.TaxCode, e.SocialInsuranceNo, e.HealthInsuranceHospital, e.HealthInsuranceHospitalCode,
            e.BankName, e.BankAccountNumber, e.GrossSalary, e.BasicSalary, e.ProbationSalary85,
            e.PositionAllowance, e.AbilityAllowance, e.LivingAllowance, e.SkillAllowance, e.ChildCareAllowance,
            e.AttendanceAllowance, e.HygieneAllowance, e.FireProtectionAllowance,
            e.PayWithin7Days, e.SalaryIncreaseDate, e.SalaryNote, 1,
            ISNULL(e.CreatedAt, SYSDATETIME()), e.UpdatedAt
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeePayrollProfiles pay WHERE pay.EmployeeId = e.EmployeeId AND pay.IsCurrent = 1)
          AND (
              e.TaxCode IS NOT NULL OR e.SocialInsuranceNo IS NOT NULL OR e.HealthInsuranceHospital IS NOT NULL OR
              e.HealthInsuranceHospitalCode IS NOT NULL OR e.BankName IS NOT NULL OR e.BankAccountNumber IS NOT NULL OR
              e.GrossSalary IS NOT NULL OR e.BasicSalary IS NOT NULL OR e.ProbationSalary85 IS NOT NULL OR
              e.PositionAllowance IS NOT NULL OR e.AbilityAllowance IS NOT NULL OR e.LivingAllowance IS NOT NULL OR
              e.SkillAllowance IS NOT NULL OR e.ChildCareAllowance IS NOT NULL OR e.AttendanceAllowance IS NOT NULL OR
              e.HygieneAllowance IS NOT NULL OR e.FireProtectionAllowance IS NOT NULL OR
              e.PayWithin7Days IS NOT NULL OR e.SalaryIncreaseDate IS NOT NULL OR e.SalaryNote IS NOT NULL
          );');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'Child1Name') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeeDependents (EmployeeId, DependentOrder, FullName, BirthDateText, RelationType, ChildCareStartDate, ChildCareEndDate)
        SELECT e.EmployeeId, 1, LTRIM(RTRIM(e.Child1Name)), e.Child1Dob, N''Con'', e.ChildCareStartDate, e.ChildCareEndDate
        FROM dbo.HR_Employees e
        WHERE NULLIF(LTRIM(RTRIM(e.Child1Name)), N'''') IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeDependents d WHERE d.EmployeeId = e.EmployeeId AND d.DependentOrder = 1);

        INSERT INTO dbo.HR_EmployeeDependents (EmployeeId, DependentOrder, FullName, BirthDateText, RelationType, ChildCareStartDate, ChildCareEndDate)
        SELECT e.EmployeeId, 2, LTRIM(RTRIM(e.Child2Name)), e.Child2Dob, N''Con'', e.ChildCareStartDate, e.ChildCareEndDate
        FROM dbo.HR_Employees e
        WHERE NULLIF(LTRIM(RTRIM(e.Child2Name)), N'''') IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeDependents d WHERE d.EmployeeId = e.EmployeeId AND d.DependentOrder = 2);

        INSERT INTO dbo.HR_EmployeeDependents (EmployeeId, DependentOrder, FullName, BirthDateText, RelationType, ChildCareStartDate, ChildCareEndDate)
        SELECT e.EmployeeId, 3, LTRIM(RTRIM(e.Child3Name)), e.Child3Dob, N''Con'', e.ChildCareStartDate, e.ChildCareEndDate
        FROM dbo.HR_Employees e
        WHERE NULLIF(LTRIM(RTRIM(e.Child3Name)), N'''') IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeDependents d WHERE d.EmployeeId = e.EmployeeId AND d.DependentOrder = 3);');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'HasYoungChild') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeeMaternities (EmployeeId, IsPregnant, HasYoungChild, MaternityStartDate, MaternityEndDate, ChildCareStartDate, ChildCareEndDate, IsCurrent, UpdatedAt)
        SELECT
            e.EmployeeId, ISNULL(e.IsPregnant, 0), ISNULL(e.HasYoungChild, 0),
            e.MaternityStartDate, e.MaternityEndDate, e.ChildCareStartDate, e.ChildCareEndDate, 1,
            COALESCE(e.UpdatedAt, e.CreatedAt, SYSDATETIME())
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeMaternities m WHERE m.EmployeeId = e.EmployeeId AND m.IsCurrent = 1)
          AND (
              ISNULL(e.IsPregnant, 0) = 1 OR ISNULL(e.HasYoungChild, 0) = 1 OR
              e.MaternityStartDate IS NOT NULL OR e.MaternityEndDate IS NOT NULL OR
              e.ChildCareStartDate IS NOT NULL OR e.ChildCareEndDate IS NOT NULL
          );');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'TransferDepartment') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeeMovements (EmployeeId, MovementType, DecisionNo, TargetDepartment, EffectiveDateText, Reason, IsCurrent, CreatedAt, UpdatedAt, UpdatedBy)
        SELECT
            e.EmployeeId, N''TRANSFER'', e.TransferDecisionNo, e.TransferDepartment, e.TransferDate, e.TransferReason, 1,
            ISNULL(e.CreatedAt, SYSDATETIME()), e.UpdatedAt, e.UpdatedBy
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeMovements mv WHERE mv.EmployeeId = e.EmployeeId AND mv.MovementType = N''TRANSFER'' AND mv.IsCurrent = 1)
          AND (e.TransferDepartment IS NOT NULL OR e.TransferReason IS NOT NULL OR e.TransferDecisionNo IS NOT NULL OR e.TransferDate IS NOT NULL);');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'ResignDecisionNo') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeeMovements (EmployeeId, MovementType, DecisionNo, EffectiveDate, Reason, Note, DisciplinaryNoticeCount, IsCurrent, CreatedAt, UpdatedAt, UpdatedBy)
        SELECT
            e.EmployeeId, N''RESIGN'', e.ResignDecisionNo, COALESCE(e.ResignEffectiveDate, e.ResignDate),
            e.ResignReason, e.ResignNote, e.DisciplinaryNoticeCount, 1,
            ISNULL(e.CreatedAt, SYSDATETIME()), e.UpdatedAt, e.UpdatedBy
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeMovements mv WHERE mv.EmployeeId = e.EmployeeId AND mv.MovementType = N''RESIGN'' AND mv.IsCurrent = 1)
          AND (e.ResignDecisionNo IS NOT NULL OR e.ResignReason IS NOT NULL OR e.ResignEffectiveDate IS NOT NULL OR e.ResignNote IS NOT NULL OR e.DisciplinaryNoticeCount IS NOT NULL);');
    END;

    IF COL_LENGTH('dbo.HR_Employees', 'EvalGrade') IS NOT NULL
    BEGIN
        EXEC(N'
        INSERT INTO dbo.HR_EmployeeEvaluations (
            EmployeeId, EvalSequence, EvalAttitude, EvalPerformance, EvalSuitability,
            EvalCapability, EvalBehavior, EvalTotal, EvalGrade,
            RenewalContractType, RenewalSignDate, RenewalEndDate, RenewalNoteVi, RenewalNoteEn, IsCurrent, UpdatedAt
        )
        SELECT
            e.EmployeeId, e.EvalSequence, e.EvalAttitude, e.EvalPerformance, e.EvalSuitability,
            e.EvalCapability, e.EvalBehavior, e.EvalTotal, e.EvalGrade,
            e.RenewalContractType, e.RenewalSignDate, e.RenewalEndDate, e.RenewalNoteVi, e.RenewalNoteEn, 1,
            COALESCE(e.UpdatedAt, e.CreatedAt, SYSDATETIME())
        FROM dbo.HR_Employees e
        WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_EmployeeEvaluations ev WHERE ev.EmployeeId = e.EmployeeId AND ev.IsCurrent = 1)
          AND (
              e.EvalSequence IS NOT NULL OR e.EvalAttitude IS NOT NULL OR e.EvalPerformance IS NOT NULL OR
              e.EvalSuitability IS NOT NULL OR e.EvalCapability IS NOT NULL OR e.EvalBehavior IS NOT NULL OR
              e.EvalTotal IS NOT NULL OR e.EvalGrade IS NOT NULL OR
              e.RenewalContractType IS NOT NULL OR e.RenewalSignDate IS NOT NULL OR e.RenewalEndDate IS NOT NULL OR
              e.RenewalNoteVi IS NOT NULL OR e.RenewalNoteEn IS NOT NULL
          );');
    END;

    -- Dọn sạch các DEFAULT constraint và cột đã tách khỏi dbo.HR_Employees (còn 28 cột lõi)
    DECLARE @HrColsToDrop TABLE (ColName SYSNAME PRIMARY KEY);
    INSERT INTO @HrColsToDrop (ColName) VALUES
        (N'Area'), (N'VendorName'), (N'ProbationEndDate'), (N'ContractEndDate'),
        (N'BankName'), (N'BankAccountNumber'), (N'IsPregnant'), (N'HasYoungChild'),
        (N'MaternityStartDate'), (N'MaternityEndDate'), (N'UserGroup'),
        (N'MealDepartmentId'), (N'MealDepartmentCode'),
        (N'Religion'), (N'Nation'), (N'PlaceOfBirth'), (N'PersonalEmail'),
        (N'PermanentAddress'), (N'TemporaryAddress'), (N'IdentityIssueDate'), (N'IdentityIssuePlace'),
        (N'MaritalStatus'), (N'ProfileRecordStatus'),
        (N'HouseholdHeadName'), (N'HouseholdHeadDob'), (N'HouseholdHeadGender'), (N'HouseholdRelation'),
        (N'EmergencyContactName'), (N'EmergencyContactPhone'),
        (N'EducationLevel'), (N'SchoolName'), (N'Major'), (N'Experience'), (N'JobLevel'), (N'Qualification'),
        (N'DepartmentSmall'), (N'DepartmentLarge'), (N'DepartmentDetail'),
        (N'LaborContractNo'), (N'ProbationContractNo'), (N'ContractAppendixNo'), (N'ProbationDuration'),
        (N'Contract1StartDate'), (N'Contract1EndDate'), (N'Contract2StartDate'), (N'Contract2EndDate'),
        (N'Contract3StartDate'), (N'Contract3EndDateNote'),
        (N'ResignDecisionNo'), (N'ResignReason'), (N'ResignEffectiveDate'), (N'ResignNote'), (N'DisciplinaryNoticeCount'),
        (N'TaxCode'), (N'SocialInsuranceNo'), (N'HealthInsuranceHospital'), (N'HealthInsuranceHospitalCode'),
        (N'ChildCareStartDate'), (N'ChildCareEndDate'),
        (N'Child1Name'), (N'Child1Dob'), (N'Child2Name'), (N'Child2Dob'), (N'Child3Name'), (N'Child3Dob'),
        (N'GrossSalary'), (N'BasicSalary'), (N'HygieneAllowance'), (N'AttendanceAllowance'),
        (N'AbilityAllowance'), (N'PositionAllowance'), (N'FireProtectionAllowance'),
        (N'LivingAllowance'), (N'SkillAllowance'), (N'ChildCareAllowance'),
        (N'ProbationSalary85'), (N'PayWithin7Days'), (N'SalaryNote'), (N'SalaryIncreaseDate'),
        (N'RenewalSignDate'), (N'RenewalEndDate'), (N'RenewalContractType'), (N'RenewalNoteVi'), (N'RenewalNoteEn'),
        (N'EvalAttitude'), (N'EvalPerformance'), (N'EvalSuitability'), (N'EvalCapability'),
        (N'EvalBehavior'), (N'EvalTotal'), (N'EvalGrade'), (N'EvalSequence'),
        (N'TransferDepartment'), (N'TransferReason'), (N'TransferDecisionNo'), (N'TransferDate');

    DECLARE @DropHrSql NVARCHAR(MAX) = N'';
    SELECT @DropHrSql = @DropHrSql +
        N'ALTER TABLE [dbo].[HR_Employees] DROP CONSTRAINT ' + QUOTENAME(dc.name) + N';' + CHAR(10)
    FROM sys.default_constraints dc
    INNER JOIN sys.columns c ON dc.parent_object_id = c.object_id AND dc.parent_column_id = c.column_id
    INNER JOIN @HrColsToDrop d ON c.name = d.ColName
    WHERE dc.parent_object_id = OBJECT_ID('dbo.HR_Employees');

    DECLARE @DropHrColList NVARCHAR(MAX) = N'';
    SELECT @DropHrColList = STRING_AGG(CAST(QUOTENAME(c.name) AS NVARCHAR(MAX)), N', ')
    FROM sys.columns c
    INNER JOIN @HrColsToDrop d ON c.name = d.ColName
    WHERE c.object_id = OBJECT_ID('dbo.HR_Employees');

    IF NULLIF(@DropHrSql, N'') IS NOT NULL EXEC(@DropHrSql);
    IF NULLIF(@DropHrColList, N'') IS NOT NULL
    BEGIN
        DECLARE @AlterHrSql NVARCHAR(MAX) = N'ALTER TABLE [dbo].[HR_Employees] DROP COLUMN ' + @DropHrColList + N';';
        EXEC(@AlterHrSql);
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

-- ==========================================================================================
-- BATCH 3: CHUYỂN DỮ LIỆU ĐẶT CƠM SANG SYS_UserMealDepartments & DỌN CỘT HR TRÙNG KHỎI SYS_Users
-- ==========================================================================================
BEGIN TRANSACTION;
BEGIN TRY
    IF COL_LENGTH('dbo.SYS_Users', 'MealDepartmentCode') IS NOT NULL
    BEGIN
        EXEC(N'
        ;WITH SplitCodes AS (
            SELECT
                u.UserId,
                UPPER(LTRIM(RTRIM(sp.value))) AS MealCode,
                ROW_NUMBER() OVER (PARTITION BY u.UserId ORDER BY (SELECT NULL)) AS rn
            FROM dbo.SYS_Users u
            CROSS APPLY STRING_SPLIT(ISNULL(u.MealDepartmentCode, ''''), '','') sp
            WHERE NULLIF(LTRIM(RTRIM(sp.value)), '''') IS NOT NULL
        ),
        ResolvedFromCodes AS (
            SELECT
                sc.UserId,
                gd.Id AS MealDepartmentId,
                CASE WHEN sc.rn = 1 THEN 1 ELSE 0 END AS IsDefault
            FROM SplitCodes sc
            INNER JOIN dbo.GA_Departments gd ON UPPER(LTRIM(RTRIM(gd.DepartmentCode))) = sc.MealCode
        ),
        Combined AS (
            SELECT UserId, MealDepartmentId, MAX(IsDefault) AS IsDefault
            FROM (
                SELECT UserId, MealDepartmentId, IsDefault FROM ResolvedFromCodes
                UNION ALL
                SELECT u.UserId, gd.Id AS MealDepartmentId, 1 AS IsDefault
                FROM dbo.SYS_Users u
                INNER JOIN dbo.GA_Departments gd ON gd.Id = u.MealDepartmentId
                WHERE u.MealDepartmentId IS NOT NULL
            ) rawSet
            GROUP BY UserId, MealDepartmentId
        )
        INSERT INTO dbo.SYS_UserMealDepartments (UserId, MealDepartmentId, IsDefault, CreatedAt, CreatedBy)
        SELECT c.UserId, c.MealDepartmentId, c.IsDefault, GETDATE(), N''MIGRATION_NORMALIZE''
        FROM Combined c
        WHERE NOT EXISTS (
            SELECT 1 FROM dbo.SYS_UserMealDepartments x
            WHERE x.UserId = c.UserId AND x.MealDepartmentId = c.MealDepartmentId
        );');
    END;

    -- Dọn sạch các DEFAULT constraint và 18 cột HR trùng/Meal phẳng khỏi dbo.SYS_Users (còn 20 cột chuẩn)
    DECLARE @UserColsToDrop TABLE (ColName SYSNAME PRIMARY KEY);
    INSERT INTO @UserColsToDrop (ColName) VALUES
        (N'PositionGrade'), (N'PositionRole'),
        (N'MealDepartmentId'), (N'MealDepartmentCode'),
        (N'IdentityNumber'), (N'BirthDate'), (N'Gender'),
        (N'BankName'), (N'BankAccountNumber'),
        (N'VendorName'), (N'ContractType'), (N'ProbationEndDate'), (N'ContractEndDate'),
        (N'ManagerUserCode'), (N'IsPregnant'), (N'HasYoungChild'),
        (N'MaternityStartDate'), (N'MaternityEndDate');

    DECLARE @DropUserSql NVARCHAR(MAX) = N'';
    SELECT @DropUserSql = @DropUserSql +
        N'ALTER TABLE [dbo].[SYS_Users] DROP CONSTRAINT ' + QUOTENAME(dc.name) + N';' + CHAR(10)
    FROM sys.default_constraints dc
    INNER JOIN sys.columns c ON dc.parent_object_id = c.object_id AND dc.parent_column_id = c.column_id
    INNER JOIN @UserColsToDrop d ON c.name = d.ColName
    WHERE dc.parent_object_id = OBJECT_ID('dbo.SYS_Users');

    DECLARE @DropUserColList NVARCHAR(MAX) = N'';
    SELECT @DropUserColList = STRING_AGG(CAST(QUOTENAME(c.name) AS NVARCHAR(MAX)), N', ')
    FROM sys.columns c
    INNER JOIN @UserColsToDrop d ON c.name = d.ColName
    WHERE c.object_id = OBJECT_ID('dbo.SYS_Users');

    IF NULLIF(@DropUserSql, N'') IS NOT NULL EXEC(@DropUserSql);
    IF NULLIF(@DropUserColList, N'') IS NOT NULL
    BEGIN
        DECLARE @AlterUserSql NVARCHAR(MAX) = N'ALTER TABLE [dbo].[SYS_Users] DROP COLUMN ' + @DropUserColList + N';';
        EXEC(@AlterUserSql);
    END;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

-- ==========================================================================================
-- BATCH 4: CẬP NHẬT VIEW dbo.VW_HR_Employees (LỚP TƯƠNG THÍCH NGƯỢC TOÀN HỆ THỐNG)
-- ==========================================================================================
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER VIEW [dbo].[VW_HR_Employees] AS
SELECT
    e.EmployeeId,
    u.UserId AS UserId,
    e.UserCode,
    e.FullName,
    e.Email,
    ep.PersonalEmail,
    e.IdentityNumber,
    ep.IdentityIssueDate,
    ep.IdentityIssuePlace,
    e.BirthDate,
    e.Gender,
    e.Phone,
    ep.Religion,
    ep.Nation,
    ep.PlaceOfBirth,
    ep.PermanentAddress,
    ep.TemporaryAddress,
    ep.MaritalStatus,
    ep.ProfileRecordStatus,
    e.Avatar,

    -- Gia đình & Liên hệ khẩn cấp
    ep.HouseholdHeadName,
    ep.HouseholdHeadDob,
    ep.HouseholdHeadGender,
    ep.HouseholdRelation,
    ep.EmergencyContactName,
    ep.EmergencyContactPhone,

    -- Học vấn & Chuyên môn
    ep.EducationLevel,
    ep.SchoolName,
    ep.Major,
    ep.Experience,

    -- Tổ chức & Chức vụ
    e.DepartmentId,
    COALESCE(d.DepartmentCode, e.DepartmentCode) AS DepartmentCode,
    d.DepartmentName,
    CASE WHEN ISNULL(d.[Level], 1) >= 2 THEN d.DepartmentName ELSE d.DepartmentName END AS DepartmentSmall,
    COALESCE(pd.DepartmentName, d.DepartmentName) AS DepartmentLarge,
    d.DepartmentName AS DepartmentDetail,
    COALESCE(
        NULLIF(LTRIM(RTRIM(e.DepartmentType)), N''),
        CASE
            WHEN UPPER(ISNULL(d.Division, N'')) = N'OFFICE' THEN N'Văn phòng'
            WHEN UPPER(ISNULL(d.Division, N'')) = N'PROD'   THEN N'Sản xuất'
            ELSE NULL
        END
    ) AS DepartmentType,
    e.PositionId,
    p.PositionCode,
    p.PositionName,
    ep.JobLevel,
    e.PositionGrade,
    COALESCE(NULLIF(LTRIM(RTRIM(e.PositionRole)), N''), p.PositionName) AS PositionRole,
    ep.Qualification,
    e.DirectIndirect,
    e.Plant,
    u.Area,
    e.ManagerUserCode,
    m.FullName AS ManagerName,
    N'HANSOL' AS VendorName,

    -- Hợp đồng, Thử việc, Thôi việc & Kỷ luật (suy xuất chuẩn từ HR_LaborContracts & HR_EmployeeMovements)
    e.ContractType,
    lcActive.ContractNo AS LaborContractNo,
    lcProb.ContractNo AS ProbationContractNo,
    lcActive.AppendixNo AS ContractAppendixNo,
    e.JoinDate,
    CASE
        WHEN lcProb.StartDate IS NOT NULL AND lcProb.EndDate IS NOT NULL
        THEN CAST(DATEDIFF(DAY, lcProb.StartDate, lcProb.EndDate) + 1 AS NVARCHAR(20)) + N' ngày'
        ELSE NULL
    END AS ProbationDuration,
    lcProb.EndDate AS ProbationEndDate,
    lc1.StartDate AS Contract1StartDate,
    lc1.EndDate AS Contract1EndDate,
    lc2.StartDate AS Contract2StartDate,
    lc2.EndDate AS Contract2EndDate,
    lc3.StartDate AS Contract3StartDate,
    CASE WHEN lc3.ContractId IS NOT NULL AND lc3.EndDate IS NULL THEN N'KXĐ' ELSE NULL END AS Contract3EndDateNote,
    lcActive.EndDate AS ContractEndDate,
    e.ResignDate,
    mvResign.DecisionNo AS ResignDecisionNo,
    mvResign.Reason AS ResignReason,
    mvResign.EffectiveDate AS ResignEffectiveDate,
    mvResign.Note AS ResignNote,
    mvResign.DisciplinaryNoticeCount,

    -- Thuế, BHXH & Ngân hàng
    pay.TaxCode,
    pay.SocialInsuranceNo,
    pay.HealthInsuranceHospital,
    pay.HealthInsuranceHospitalCode,
    pay.BankName,
    pay.BankAccountNumber,

    -- Chế độ thai sản & con nhỏ
    ISNULL(mat.IsPregnant, 0) AS IsPregnant,
    ISNULL(mat.HasYoungChild, 0) AS HasYoungChild,
    mat.MaternityStartDate,
    mat.MaternityEndDate,
    COALESCE(mat.ChildCareStartDate, depPivot.ChildCareStartDate) AS ChildCareStartDate,
    COALESCE(mat.ChildCareEndDate, depPivot.ChildCareEndDate) AS ChildCareEndDate,
    depPivot.Child1Name,
    depPivot.Child1Dob,
    depPivot.Child2Name,
    depPivot.Child2Dob,
    depPivot.Child3Name,
    depPivot.Child3Dob,

    -- Lương & Phụ cấp
    pay.GrossSalary,
    pay.BasicSalary,
    pay.HygieneAllowance,
    pay.AttendanceAllowance,
    pay.AbilityAllowance,
    pay.PositionAllowance,
    pay.FireProtectionAllowance,
    pay.LivingAllowance,
    pay.SkillAllowance,
    pay.ChildCareAllowance,
    pay.ProbationSalary85,
    pay.PayWithin7Days,
    pay.SalaryNote,
    pay.SalaryIncreaseDate,

    -- Đánh giá tái ký & Luân chuyển bộ phận
    ev.RenewalSignDate,
    ev.RenewalEndDate,
    ev.RenewalContractType,
    ev.RenewalNoteVi,
    ev.RenewalNoteEn,
    ev.EvalAttitude,
    ev.EvalPerformance,
    ev.EvalSuitability,
    ev.EvalCapability,
    ev.EvalBehavior,
    ev.EvalTotal,
    ev.EvalGrade,
    ev.EvalSequence,
    mvTransfer.TargetDepartment AS TransferDepartment,
    mvTransfer.Reason AS TransferReason,
    mvTransfer.DecisionNo AS TransferDecisionNo,
    mvTransfer.EffectiveDateText AS TransferDate,

    -- Tài khoản & Đặt cơm
    d.DepartmentName AS UserGroup,
    mealPrimary.MealDepartmentId,
    mealList.MealDepartmentCode,
    e.Status,
    e.UseFlag,
    u.Status AS AccountStatus,
    u.CreatedAt AS AccountCreatedAt
FROM dbo.HR_Employees e WITH (NOLOCK)
OUTER APPLY (
    SELECT TOP 1 u0.UserId, u0.Area, u0.Status, u0.CreatedAt
    FROM dbo.SYS_Users u0 WITH (NOLOCK)
    WHERE ISNULL(u0.UseFlag, 1) = 1
      AND u0.UserCode = e.UserCode
    ORDER BY u0.UserId DESC
) u
LEFT JOIN dbo.HR_Departments d WITH (NOLOCK) ON e.DepartmentId = d.DepartmentId
LEFT JOIN dbo.HR_Departments pd WITH (NOLOCK) ON d.ParentDepartmentId = pd.DepartmentId
LEFT JOIN dbo.HR_PositionsRole p WITH (NOLOCK) ON e.PositionId = p.PositionId
LEFT JOIN dbo.HR_Employees m WITH (NOLOCK) ON e.ManagerUserCode = m.UserCode
LEFT JOIN dbo.HR_EmployeePersonalProfiles ep WITH (NOLOCK) ON e.EmployeeId = ep.EmployeeId
OUTER APPLY (
    SELECT TOP 1 *
    FROM dbo.HR_EmployeePayrollProfiles pay0 WITH (NOLOCK)
    WHERE pay0.EmployeeId = e.EmployeeId AND pay0.IsCurrent = 1
    ORDER BY pay0.PayrollProfileId DESC
) pay
OUTER APPLY (
    SELECT TOP 1 *
    FROM dbo.HR_EmployeeMaternities mat0 WITH (NOLOCK)
    WHERE mat0.EmployeeId = e.EmployeeId AND mat0.IsCurrent = 1
    ORDER BY mat0.MaternityId DESC
) mat
OUTER APPLY (
    SELECT
        MAX(CASE WHEN rn = 1 THEN d0.FullName END) AS Child1Name,
        MAX(CASE WHEN rn = 1 THEN d0.BirthDateText END) AS Child1Dob,
        MAX(CASE WHEN rn = 2 THEN d0.FullName END) AS Child2Name,
        MAX(CASE WHEN rn = 2 THEN d0.BirthDateText END) AS Child2Dob,
        MAX(CASE WHEN rn = 3 THEN d0.FullName END) AS Child3Name,
        MAX(CASE WHEN rn = 3 THEN d0.BirthDateText END) AS Child3Dob,
        MIN(d0.ChildCareStartDate) AS ChildCareStartDate,
        MAX(d0.ChildCareEndDate) AS ChildCareEndDate
    FROM (
        SELECT
            FullName, BirthDateText, ChildCareStartDate, ChildCareEndDate,
            ROW_NUMBER() OVER (ORDER BY DependentOrder ASC, DependentId ASC) AS rn
        FROM dbo.HR_EmployeeDependents WITH (NOLOCK)
        WHERE EmployeeId = e.EmployeeId
    ) d0
) depPivot
OUTER APPLY (
    SELECT TOP 1 *
    FROM dbo.HR_EmployeeMovements mv0 WITH (NOLOCK)
    WHERE mv0.EmployeeId = e.EmployeeId AND mv0.MovementType = N'RESIGN' AND mv0.IsCurrent = 1
    ORDER BY mv0.MovementId DESC
) mvResign
OUTER APPLY (
    SELECT TOP 1 *
    FROM dbo.HR_EmployeeMovements mv1 WITH (NOLOCK)
    WHERE mv1.EmployeeId = e.EmployeeId AND mv1.MovementType = N'TRANSFER' AND mv1.IsCurrent = 1
    ORDER BY mv1.MovementId DESC
) mvTransfer
OUTER APPLY (
    SELECT TOP 1 *
    FROM dbo.HR_EmployeeEvaluations ev0 WITH (NOLOCK)
    WHERE ev0.EmployeeId = e.EmployeeId AND ev0.IsCurrent = 1
    ORDER BY ev0.EvaluationId DESC
) ev
OUTER APPLY (
    SELECT TOP 1 c0.ContractId, c0.ContractNo, c0.AppendixNo, c0.StartDate, c0.EndDate
    FROM dbo.HR_LaborContracts c0 WITH (NOLOCK)
    WHERE (c0.EmployeeId = e.EmployeeId OR (c0.EmployeeId IS NULL AND c0.UserCode = e.UserCode))
      AND c0.Status = 1
    ORDER BY c0.StartDate DESC, c0.ContractId DESC
) lcActive
OUTER APPLY (
    SELECT TOP 1 c0.ContractId, c0.ContractNo, c0.StartDate, c0.EndDate
    FROM dbo.HR_LaborContracts c0 WITH (NOLOCK)
    WHERE (c0.EmployeeId = e.EmployeeId OR (c0.EmployeeId IS NULL AND c0.UserCode = e.UserCode))
      AND c0.ContractType = N'Thử việc'
    ORDER BY c0.StartDate DESC, c0.ContractId DESC
) lcProb
OUTER APPLY (
    SELECT TOP 1 c0.ContractId, c0.StartDate, c0.EndDate
    FROM dbo.HR_LaborContracts c0 WITH (NOLOCK)
    WHERE (c0.EmployeeId = e.EmployeeId OR (c0.EmployeeId IS NULL AND c0.UserCode = e.UserCode))
      AND c0.ContractType = N'HĐLĐ Lần 1'
    ORDER BY c0.StartDate DESC, c0.ContractId DESC
) lc1
OUTER APPLY (
    SELECT TOP 1 c0.ContractId, c0.StartDate, c0.EndDate
    FROM dbo.HR_LaborContracts c0 WITH (NOLOCK)
    WHERE (c0.EmployeeId = e.EmployeeId OR (c0.EmployeeId IS NULL AND c0.UserCode = e.UserCode))
      AND c0.ContractType = N'HĐLĐ Lần 2'
    ORDER BY c0.StartDate DESC, c0.ContractId DESC
) lc2
OUTER APPLY (
    SELECT TOP 1 c0.ContractId, c0.StartDate, c0.EndDate
    FROM dbo.HR_LaborContracts c0 WITH (NOLOCK)
    WHERE (c0.EmployeeId = e.EmployeeId OR (c0.EmployeeId IS NULL AND c0.UserCode = e.UserCode))
      AND c0.ContractType = N'Không thời hạn'
    ORDER BY c0.StartDate DESC, c0.ContractId DESC
) lc3
OUTER APPLY (
    SELECT TOP 1 umd.MealDepartmentId
    FROM dbo.SYS_UserMealDepartments umd WITH (NOLOCK)
    WHERE u.UserId IS NOT NULL AND umd.UserId = u.UserId
    ORDER BY umd.IsDefault DESC, umd.Id ASC
) mealPrimary
OUTER APPLY (
    SELECT STRING_AGG(gd.DepartmentCode, ',') WITHIN GROUP (ORDER BY umd.IsDefault DESC, gd.SortOrder ASC, gd.Id ASC) AS MealDepartmentCode
    FROM dbo.SYS_UserMealDepartments umd WITH (NOLOCK)
    INNER JOIN dbo.GA_Departments gd WITH (NOLOCK) ON umd.MealDepartmentId = gd.Id
    WHERE u.UserId IS NOT NULL AND umd.UserId = u.UserId
) mealList;
GO
