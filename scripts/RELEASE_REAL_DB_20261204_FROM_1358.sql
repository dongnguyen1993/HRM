-- ==========================================================================================
-- HRM ENTERPRISE — SCRIPT TỔNG HỢP TRIỂN KHAI CSDL REAL (TỪ 13:58 NGÀY 04/12/2026)
-- Mốc trước đó: Root commit 6c1acd9 (13:58:13) | Backend 086ad6a | Frontend 19c8bad
-- Bao gồm 5 migration chuẩn hóa (theo đúng thứ tự, 100% Idempotent — chạy lại an toàn):
--   1. V20261204_03 : Thêm cột SeasonalEffectEnabled trên dbo.SYS_UserThemeSettings
--   2. V20261204_04 : Tạo bảng dbo.HR_ShiftGroupSchedules, backfill & nâng cấp sp_CalculateTimesheetEngine
--   3. V20261204_05 : Chuẩn hóa IsMealBreakPaid = 1 cho ca đêm SHIFT_OFFICE_NIGHT
--   4. V20261204_06 : Thêm AllowSelfRequest, DeductsAnnualQuota (HR_LeaveTypes) & WorkingDays (HR_WorkRequests)
--   5. V20261204_07 : Thêm menu ESS 1010_ESS_TEAM_SHIFT_GROUPS & nhóm quyền DEPT_SHIFT_COORDINATOR
--   6. Ghi nhận 5 MigrationId vào dbo.__DbMigrationHistory để đồng bộ với DatabaseInitializer
-- Hướng dẫn: Chọn đúng Database REAL trong SSMS rồi nhấn Execute (F5).
-- ==========================================================================================

-- ##########################################################################################
-- PHẦN 1/5: V20261204_03__Add_SeasonalEffectEnabled_To_SYS_UserThemeSettings.sql
-- ##########################################################################################
-- ==========================================================================================
-- Migration: V20261204_03__Add_SeasonalEffectEnabled_To_SYS_UserThemeSettings.sql
-- Mục đích:
--   Bổ sung cột SeasonalEffectEnabled (BIT NOT NULL DEFAULT 1) vào bảng dbo.SYS_UserThemeSettings
--   để lưu tùy chọn bật/tắt chủ đề & hiệu ứng lễ hội riêng của từng tài khoản trong DB
--   (đồng bộ sau khi đăng xuất/đăng nhập lại và trên mọi thiết bị).
--   Idempotent: Chạy lại nhiều lần an toàn.
-- ==========================================================================================

SET NOCOUNT ON;

IF COL_LENGTH('dbo.SYS_UserThemeSettings', 'SeasonalEffectEnabled') IS NULL
BEGIN
    ALTER TABLE dbo.SYS_UserThemeSettings
        ADD SeasonalEffectEnabled BIT NOT NULL
            CONSTRAINT DF_SYS_UserThemeSettings_SeasonalEffectEnabled DEFAULT 1;
    PRINT N'Đã thêm cột SeasonalEffectEnabled vào bảng dbo.SYS_UserThemeSettings.';
END;
GO

-- ##########################################################################################
-- PHẦN 2/5: V20261204_04__Phase2_P0_ShiftSchedules_And_TimesheetEngine.sql
-- ##########################################################################################
-- ==========================================================================================
-- Migration: V20261204_04__Phase2_P0_ShiftSchedules_And_TimesheetEngine.sql
-- Mục đích (Bước 2 - Nhóm 1 P0):
--   1. Tạo bảng dbo.HR_ShiftGroupSchedules (11 cột <= 25) lưu lịch sử giai đoạn áp dụng ca
--      theo khoảng [EffectiveFrom..EffectiveTo] cho từng Nhóm/Line (HR_ShiftGroups) để khi
--      đổi ca / xoay ca tuần sau không làm mất hoặc sai lệch phân ca của các tuần quá khứ.
--   2. Khởi tạo dữ liệu nền (idempotent) vào HR_ShiftGroupSchedules từ 60 nhóm hiện hành.
--   3. Nâng cấp dbo.sp_CalculateTimesheetEngine:
--      - Tôn trọng SYS_DeviceSetup.UseFlag = 1 (bỏ qua lượt quẹt từ thiết bị đã tắt/xóa mềm).
--      - Đọc phân ca nhóm theo giai đoạn ngày từ HR_ShiftGroupSchedules (fallback HR_ShiftGroups).
--      - Khớp WeekendDays chuẩn token (MON..SUN) và phòng thủ cả chuỗi số ISO (1..7).
--   Script hoàn toàn Idempotent.
-- ==========================================================================================

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ==========================================================================================
-- BATCH 1: TẠO BẢNG dbo.HR_ShiftGroupSchedules & BACKFILL DỮ LIỆU NỀN
-- ==========================================================================================
IF OBJECT_ID('dbo.HR_ShiftGroupSchedules', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[HR_ShiftGroupSchedules] (
        [ScheduleId]    INT IDENTITY(1,1) NOT NULL,
        [GroupId]       INT               NOT NULL,
        [ShiftId]       INT               NOT NULL,
        [EffectiveFrom] DATE              NOT NULL,
        [EffectiveTo]   DATE              NULL,
        [Note]          NVARCHAR(255)     NULL,
        [UseFlag]       INT               NOT NULL CONSTRAINT [DF_HR_ShiftGroupSchedules_UseFlag] DEFAULT (1),
        [CreatedAt]     DATETIME          NOT NULL CONSTRAINT [DF_HR_ShiftGroupSchedules_CreatedAt] DEFAULT (GETDATE()),
        [CreatedBy]     NVARCHAR(50)      NULL,
        [UpdatedAt]     DATETIME          NULL,
        [UpdatedBy]     NVARCHAR(50)      NULL,

        CONSTRAINT [PK_HR_ShiftGroupSchedules] PRIMARY KEY CLUSTERED ([ScheduleId] ASC),
        CONSTRAINT [FK_HR_ShiftGroupSchedules_Group] FOREIGN KEY ([GroupId])
            REFERENCES [dbo].[HR_ShiftGroups] ([GroupId]) ON DELETE CASCADE,
        CONSTRAINT [FK_HR_ShiftGroupSchedules_WorkShifts] FOREIGN KEY ([ShiftId])
            REFERENCES [dbo].[HR_WorkShifts] ([ShiftId])
    );

    CREATE NONCLUSTERED INDEX [IX_HR_ShiftGroupSchedules_Group_Eff]
        ON [dbo].[HR_ShiftGroupSchedules] ([GroupId], [UseFlag], [EffectiveFrom] DESC, [EffectiveTo])
        INCLUDE ([ShiftId]);

    PRINT N'[HR] Đã tạo bảng dbo.HR_ShiftGroupSchedules thành công.';
END;
GO

-- Backfill các nhóm hiện hành chưa có lịch giai đoạn ca trong HR_ShiftGroupSchedules
INSERT INTO dbo.HR_ShiftGroupSchedules (
    GroupId, ShiftId, EffectiveFrom, EffectiveTo, Note, UseFlag, CreatedAt, CreatedBy
)
SELECT
    g.GroupId,
    g.ShiftId,
    g.EffectiveFrom,
    g.EffectiveTo,
    N'Khởi tạo từ cấu hình nhóm ca hiện hành',
    1,
    ISNULL(g.CreatedAt, GETDATE()),
    g.CreatedBy
FROM dbo.HR_ShiftGroups g
WHERE NOT EXISTS (
    SELECT 1
    FROM dbo.HR_ShiftGroupSchedules s
    WHERE s.GroupId = g.GroupId
      AND s.UseFlag = 1
);
GO

-- ==========================================================================================
-- BATCH 2: NÂNG CẤP STORED PROCEDURE dbo.sp_CalculateTimesheetEngine
-- ==========================================================================================
CREATE OR ALTER PROCEDURE [dbo].[sp_CalculateTimesheetEngine]
    @FromDate DATE,
    @ToDate DATE,
    @OperatorCode NVARCHAR(50) = 'SYSTEM',
    @UserCodeFilter NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @NowVn DATETIME = DATEADD(HOUR, 7, GETUTCDATE());
        DECLARE @TodayVn DATE = CAST(@NowVn AS DATE);
        DECLARE @FilterClean NVARCHAR(50) = NULLIF(LTRIM(RTRIM(ISNULL(@UserCodeFilter, N''))), N'');

        -- =========================================================================
        -- 0. NẠP CHÍNH SÁCH KHỐI (HR_WorkPolicies) & CẤU HÌNH CA (HR_WorkShifts)
        -- =========================================================================
        DECLARE @OfficePolicyId INT = 1;
        DECLARE @ProdPolicyId INT = 2;

        SELECT TOP 1 @OfficePolicyId = PolicyId
        FROM dbo.HR_WorkPolicies WITH (NOLOCK)
        WHERE UPPER(LTRIM(RTRIM(PolicyCode))) = N'OFFICE' AND ISNULL(UseFlag, 1) = 1;

        SELECT TOP 1 @ProdPolicyId = PolicyId
        FROM dbo.HR_WorkPolicies WITH (NOLOCK)
        WHERE UPPER(LTRIM(RTRIM(PolicyCode))) IN (N'PRODUCTION', N'PROD') AND ISNULL(UseFlag, 1) = 1;

        DECLARE @OfficeDayShiftId INT = 1,    @OfficeDayStart TIME(7) = '07:30:00',   @OfficeDayEnd TIME(7) = '18:00:00',   @OfficeDayBreakStart TIME(7) = '12:06:00',   @OfficeDayBreakEnd TIME(7) = '13:00:00',   @OfficeDayBreakMins INT = 54,  @OfficeDayGrace INT = 5,   @OfficeDayOvernight BIT = 0;
        DECLARE @OfficeNightShiftId INT = 2,  @OfficeNightStart TIME(7) = '20:00:00', @OfficeNightEnd TIME(7) = '05:36:00', @OfficeNightBreakStart TIME(7) = '00:00:00', @OfficeNightBreakEnd TIME(7) = '00:45:00', @OfficeNightBreakMins INT = 0, @OfficeNightGrace INT = 5, @OfficeNightOvernight BIT = 1;
        DECLARE @ProdDayShiftId INT = NULL,   @ProdDayEffectiveFrom DATE = '2026-12-11';
        DECLARE @ProdNightShiftId INT = NULL, @ProdNightEffectiveFrom DATE = '2026-12-11';

        SELECT TOP 1
            @OfficeDayShiftId     = ShiftId,
            @OfficeDayStart       = StartTime,
            @OfficeDayEnd         = EndTime,
            @OfficeDayBreakStart  = ISNULL(BreakStartTime, '12:06:00'),
            @OfficeDayBreakEnd    = ISNULL(BreakEndTime, '13:00:00'),
            @OfficeDayBreakMins   = ISNULL(BreakMinutes, 54),
            @OfficeDayGrace       = ISNULL(GracePeriodMinutes, 5),
            @OfficeDayOvernight   = ISNULL(IsOvernight, 0)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode IN ('SHIFT_OFFICE_DAY', 'SHIFT_DAY') AND UseFlag = 1
        ORDER BY CASE WHEN ShiftCode = 'SHIFT_OFFICE_DAY' THEN 0 ELSE 1 END;

        SELECT TOP 1
            @OfficeNightShiftId     = ShiftId,
            @OfficeNightStart       = StartTime,
            @OfficeNightEnd         = EndTime,
            @OfficeNightBreakStart  = ISNULL(BreakStartTime, '00:00:00'),
            @OfficeNightBreakEnd    = ISNULL(BreakEndTime, '00:45:00'),
            @OfficeNightBreakMins   = ISNULL(BreakMinutes, 0),
            @OfficeNightGrace       = ISNULL(GracePeriodMinutes, 5),
            @OfficeNightOvernight   = ISNULL(IsOvernight, 1)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode IN ('SHIFT_OFFICE_NIGHT', 'SHIFT_NIGHT') AND UseFlag = 1
        ORDER BY CASE WHEN ShiftCode = 'SHIFT_OFFICE_NIGHT' THEN 0 ELSE 1 END;

        SELECT TOP 1
            @ProdDayShiftId       = ShiftId,
            @ProdDayEffectiveFrom = ISNULL(EffectiveFrom, '2026-12-11')
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode = 'SHIFT_PROD_DAY' AND UseFlag = 1;

        SELECT TOP 1
            @ProdNightShiftId       = ShiftId,
            @ProdNightEffectiveFrom = ISNULL(EffectiveFrom, '2026-12-11')
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode = 'SHIFT_PROD_NIGHT' AND UseFlag = 1;

        IF OBJECT_ID('tempdb..#ShiftConfigs') IS NOT NULL DROP TABLE #ShiftConfigs;
        CREATE TABLE #ShiftConfigs (
            ShiftId INT PRIMARY KEY,
            PolicyId INT NULL,
            StartTime TIME(7) NOT NULL,
            EndTime TIME(7) NOT NULL,
            BreakStartTime TIME(7) NULL,
            BreakEndTime TIME(7) NULL,
            BreakMinutes INT NOT NULL,
            IsMealBreakPaid BIT NOT NULL,
            GracePeriodMinutes INT NOT NULL,
            TotalWorkHours DECIMAL(5,2) NOT NULL,
            IsOvernight BIT NOT NULL
        );

        INSERT INTO #ShiftConfigs (
            ShiftId, PolicyId, StartTime, EndTime, BreakStartTime, BreakEndTime,
            BreakMinutes, IsMealBreakPaid, GracePeriodMinutes, TotalWorkHours, IsOvernight
        )
        SELECT
            ShiftId,
            PolicyId,
            StartTime,
            EndTime,
            BreakStartTime,
            BreakEndTime,
            ISNULL(BreakMinutes, 0),
            ISNULL(IsMealBreakPaid, 0),
            ISNULL(GracePeriodMinutes, 5),
            ISNULL(TotalWorkHours, 8.0),
            ISNULL(IsOvernight, 0)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE UseFlag = 1;

        IF NOT EXISTS (SELECT 1 FROM #ShiftConfigs WHERE ShiftId = @OfficeDayShiftId)
            INSERT INTO #ShiftConfigs VALUES (@OfficeDayShiftId, @OfficePolicyId, @OfficeDayStart, @OfficeDayEnd, @OfficeDayBreakStart, @OfficeDayBreakEnd, @OfficeDayBreakMins, 0, @OfficeDayGrace, 9.6, @OfficeDayOvernight);
        IF NOT EXISTS (SELECT 1 FROM #ShiftConfigs WHERE ShiftId = @OfficeNightShiftId)
            INSERT INTO #ShiftConfigs VALUES (@OfficeNightShiftId, @OfficePolicyId, @OfficeNightStart, @OfficeNightEnd, @OfficeNightBreakStart, @OfficeNightBreakEnd, @OfficeNightBreakMins, 1, @OfficeNightGrace, 9.6, @OfficeNightOvernight);

        -- =========================================================================
        -- 1. TẠO BẢNG NGÀY TRONG KỲ [@FromDate, @ToDate]
        -- =========================================================================
        IF OBJECT_ID('tempdb..#DatesInRange') IS NOT NULL DROP TABLE #DatesInRange;
        CREATE TABLE #DatesInRange (
            WorkDate DATE NOT NULL PRIMARY KEY
        );

        ;WITH DateSeq AS (
            SELECT @FromDate AS Dt
            UNION ALL
            SELECT DATEADD(DAY, 1, Dt) FROM DateSeq WHERE Dt < @ToDate
        )
        INSERT INTO #DatesInRange (WorkDate)
        SELECT Dt FROM DateSeq
        OPTION (MAXRECURSION 400);

        -- =========================================================================
        -- 2. LỌC & KHỬ TRÙNG DỮ LIỆU QUẸT THẺ THÔ (LOẠI CANTEEN & LOG LỖI)
        -- =========================================================================
        IF OBJECT_ID('tempdb..#RawPunches') IS NOT NULL DROP TABLE #RawPunches;

        SELECT
            LTRIM(RTRIM(m.UserCode)) AS CleanUserCode,
            m.LogTimestamp,
            CAST(m.LogTimestamp AS DATE) AS PunchDate,
            CAST(m.LogTimestamp AS TIME(7)) AS PunchTime,
            MAX(ISNULL(m.UserName, N'')) AS CleanUserName,
            MAX(ISNULL(m.UserGroup, N'')) AS UserGroup,

            MAX(CASE WHEN d.GateDirection = 'GATE_IN'  OR m.DeviceName LIKE '%GATE_IN%'  THEN 1 ELSE 0 END) AS IsGateIn,
            MAX(CASE WHEN d.GateDirection = 'GATE_OUT' OR m.DeviceName LIKE '%GATE_OUT%' THEN 1 ELSE 0 END) AS IsGateOut,
            MAX(CASE
                WHEN d.GateDirection = 'WORKSHOP'
                  OR m.DeviceName LIKE '%PROD_FINGER%'
                  OR m.DeviceName LIKE 'FINGER_%'
                THEN 1 ELSE 0
            END) AS IsWorkshopDevice,
            MAX(CASE
                WHEN d.GateDirection = 'OFFICE'
                  OR m.DeviceName LIKE '%MAINOFFICE%'
                THEN 1 ELSE 0
            END) AS IsOfficeDevice,
            MAX(CASE
                WHEN (d.GateDirection IN ('WORKSHOP', 'OFFICE')
                      OR m.DeviceName LIKE '%PROD_FINGER%'
                      OR m.DeviceName LIKE '%MAINOFFICE%'
                      OR m.DeviceName LIKE '%FINGER%')
                 AND ISNULL(d.GateDirection, '') <> 'CANTEEN'
                 AND m.DeviceName NOT LIKE '%CANTEEN%'
                THEN 1 ELSE 0
            END) AS IsInternalDevice
        INTO #RawPunches
        FROM dbo.HR_MachineRecords m WITH (NOLOCK)
        OUTER APPLY (
            SELECT TOP 1 ds.GateDirection, ds.UseFlag
            FROM dbo.SYS_DeviceSetup ds WITH (NOLOCK)
            WHERE (m.DeviceName IS NOT NULL AND ds.DeviceName = m.DeviceName)
               OR (m.DeviceId IS NOT NULL AND LTRIM(RTRIM(m.DeviceId)) <> '' AND ds.BioStarDeviceId = m.DeviceId)
            ORDER BY ISNULL(ds.UseFlag, 1) DESC, ds.DeviceId DESC
        ) d
        WHERE m.LogTimestamp >= DATEADD(DAY, -1, CAST(@FromDate AS DATETIME))
          AND m.LogTimestamp <  DATEADD(DAY,  2, CAST(@ToDate   AS DATETIME))
          AND ISNULL(m.UseFlag, 1) = 1
          AND ISNULL(d.UseFlag, 1) = 1
          AND m.EventDescription LIKE '%authentication succeeded%'
          AND m.EventDescription NOT LIKE '%failed%'
          AND m.EventDescription NOT LIKE '%update%'
          AND m.EventDescription NOT LIKE '%enrollment%'
          AND m.EventDescription NOT LIKE '%Door%'
          AND ISNULL(d.GateDirection, '') <> 'CANTEEN'
          AND m.DeviceName NOT LIKE '%CANTEEN%'
          AND (@FilterClean IS NULL OR m.UserCode LIKE '%' + @FilterClean + '%')
        GROUP BY LTRIM(RTRIM(m.UserCode)), m.LogTimestamp;

        CREATE CLUSTERED INDEX IX_RawPunches ON #RawPunches(CleanUserCode, LogTimestamp);

        -- =========================================================================
        -- 3. NẠP DANH SÁCH NHÂN VIÊN & XÁC ĐỊNH KHỐI (IS_PRODUCTION / POLICY_ID)
        --    Ưu tiên: HR_Employees.DepartmentType -> HR_Departments.Division -> BioStar Group -> Thiết bị
        -- =========================================================================
        IF OBJECT_ID('tempdb..#EmpDivision') IS NOT NULL DROP TABLE #EmpDivision;

        ;WITH EmpDept AS (
            SELECT
                LTRIM(RTRIM(e.UserCode)) AS UserCode,
                MAX(e.EmployeeId) AS EmployeeId,
                MAX(NULLIF(LTRIM(RTRIM(e.FullName)), N'')) AS FullName,
                MAX(NULLIF(LTRIM(RTRIM(COALESCE(dept.DepartmentName, e.DepartmentCode))), N'')) AS DeptName,
                MIN(e.JoinDate) AS JoinDate,
                MAX(e.ResignDate) AS ResignDate,
                MAX(CASE WHEN ISNULL(e.UseFlag, 1) = 1 AND ISNULL(e.Status, 1) = 1 THEN 1 ELSE 0 END) AS IsActiveEmp,
                MAX(CASE
                    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'SAN XUAT', N'PROD', N'PRODUCTION')
                        THEN 1 ELSE 0
                END) AS IsEmpProdType,
                MAX(CASE
                    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'VAN PHONG', N'OFFICE')
                        THEN 1 ELSE 0
                END) AS IsEmpOfficeType,
                MAX(CASE WHEN UPPER(ISNULL(dept.Division, N'')) = N'PROD' THEN 1 ELSE 0 END) AS IsProdDept,
                MAX(CASE WHEN UPPER(ISNULL(dept.Division, N'')) = N'OFFICE' THEN 1 ELSE 0 END) AS IsOfficeDept
            FROM dbo.HR_Employees e WITH (NOLOCK)
            LEFT JOIN dbo.HR_Departments dept WITH (NOLOCK)
                ON e.DepartmentId = dept.DepartmentId
                OR (e.DepartmentId IS NULL AND e.DepartmentCode IS NOT NULL AND e.DepartmentCode = dept.DepartmentCode)
            WHERE ISNULL(e.UseFlag, 1) = 1
              AND LTRIM(RTRIM(ISNULL(e.UserCode, N''))) <> N''
              AND (@FilterClean IS NULL OR e.UserCode LIKE '%' + @FilterClean + '%')
            GROUP BY LTRIM(RTRIM(e.UserCode))
        ),
        RawUsers AS (
            SELECT
                r.CleanUserCode AS UserCode,
                MAX(NULLIF(r.CleanUserName, N'')) AS FullName,
                MAX(NULLIF(r.UserGroup, N'')) AS UserGroup,
                MAX(r.IsWorkshopDevice) AS HasWorkshopPunch,
                MAX(r.IsOfficeDevice) AS HasOfficePunch
            FROM #RawPunches r
            GROUP BY r.CleanUserCode
        ),
        ExtraRequestUsers AS (
            SELECT DISTINCT LTRIM(RTRIM(u.UserCode)) AS UserCode
            FROM dbo.HR_WorkRequests wr WITH (NOLOCK)
            INNER JOIN dbo.SYS_Users u WITH (NOLOCK) ON wr.UserId = u.UserId
            WHERE wr.Status = 'APPROVED'
              AND UPPER(LTRIM(RTRIM(ISNULL(wr.RequestType, N'')))) NOT IN (N'OVERTIME', N'OT')
              AND CAST(wr.StartDate AS DATE) <= @ToDate
              AND CAST(wr.EndDate AS DATE) >= @FromDate
              AND LTRIM(RTRIM(ISNULL(u.UserCode, N''))) <> N''
              AND (@FilterClean IS NULL OR u.UserCode LIKE '%' + @FilterClean + '%')
            UNION
            SELECT DISTINCT LTRIM(RTRIM(ot.UserCode)) AS UserCode
            FROM dbo.HR_OtRegistrations ot WITH (NOLOCK)
            WHERE ot.ApprovalStatus = 'APPROVED'
              AND ISNULL(ot.UseFlag, 1) = 1
              AND ot.WorkDate BETWEEN @FromDate AND @ToDate
              AND LTRIM(RTRIM(ISNULL(ot.UserCode, N''))) <> N''
              AND (@FilterClean IS NULL OR ot.UserCode LIKE '%' + @FilterClean + '%')
        ),
        AllUserCodes AS (
            SELECT UserCode FROM EmpDept
            UNION
            SELECT UserCode FROM RawUsers
            UNION
            SELECT UserCode FROM ExtraRequestUsers
        ),
        SysUserLookup AS (
            SELECT
                LTRIM(RTRIM(UserCode)) AS UserCode,
                MAX(UserId) AS UserId,
                MAX(NULLIF(LTRIM(RTRIM(FullName)), N'')) AS FullName
            FROM dbo.SYS_Users WITH (NOLOCK)
            WHERE LTRIM(RTRIM(ISNULL(UserCode, N''))) <> N''
            GROUP BY LTRIM(RTRIM(UserCode))
        )
        SELECT
            auc.UserCode,
            ed.EmployeeId,
            su.UserId,
            COALESCE(ed.FullName, ru.FullName, su.FullName, auc.UserCode) AS FullName,
            COALESCE(ed.DeptName, ru.UserGroup, N'Chưa xếp nhóm') AS UserGroup,
            ed.JoinDate,
            ed.ResignDate,
            ISNULL(ed.IsActiveEmp, 0) AS IsActiveEmp,
            CASE
                WHEN ISNULL(ed.IsEmpProdType, 0) = 1 THEN 1
                WHEN ISNULL(ed.IsEmpOfficeType, 0) = 1 THEN 0
                WHEN ISNULL(ed.IsProdDept, 0) = 1 THEN 1
                WHEN ISNULL(ed.IsOfficeDept, 0) = 1 THEN 0
                WHEN UPPER(LTRIM(RTRIM(ISNULL(ru.UserGroup, N'')))) IN (
                    '3IN1', 'PBA', 'LCM', 'QC', 'MATERIAL', 'WAREHOUSE',
                    'TECHNICAL PRODUCT', 'TECHNOLOGY PRODUCT', 'EHS',
                    'PART TIME', 'MI', 'AI', 'SMPS SMT', 'VB SMT',
                    'WIP', 'DSP', 'INTERN', 'OFFICE PRODUCT', 'PRODUCTION', 'PROD'
                ) THEN 1
                WHEN UPPER(LTRIM(RTRIM(ISNULL(ru.UserGroup, N'')))) IN (
                    'HR', 'IT', 'ACC', 'PUR', 'PLANNING', 'EXIM',
                    'SALE', 'PRESIDENT', 'KOREAN', 'KOREAN HEVH',
                    'GA', 'BAO VE', 'VE SINH'
                ) THEN 0
                WHEN ISNULL(ru.HasWorkshopPunch, 0) = 1 AND ISNULL(ru.HasOfficePunch, 0) = 0 THEN 1
                ELSE 0
            END AS IsProduction
        INTO #EmpDivision
        FROM AllUserCodes auc
        LEFT JOIN EmpDept ed ON auc.UserCode = ed.UserCode
        LEFT JOIN RawUsers ru ON auc.UserCode = ru.UserCode
        LEFT JOIN SysUserLookup su ON auc.UserCode = su.UserCode;

        CREATE UNIQUE CLUSTERED INDEX IX_EmpDivision ON #EmpDivision(UserCode);

        -- =========================================================================
        -- 4. NHẬN DIỆN CA ĐÊM TRƯỚC (BAO GỒM @FromDate - 1) ĐỂ KHỬ LƯỢT TAN CA SÁNG D+1
        -- =========================================================================
        IF OBJECT_ID('tempdb..#NightShifts') IS NOT NULL DROP TABLE #NightShifts;

        ;WITH DailyPunchSummary AS (
            SELECT
                r.CleanUserCode AS UserCode,
                r.PunchDate AS WorkDate,
                MIN(CASE WHEN r.IsGateIn = 1 AND r.PunchTime BETWEEN '05:00:00' AND '14:30:00' THEN r.LogTimestamp END) AS DayGateIn,
                MIN(CASE WHEN r.IsInternalDevice = 1 AND r.PunchTime BETWEEN '05:30:00' AND '09:00:00' THEN r.LogTimestamp END) AS MorningInternal,
                MIN(CASE WHEN r.IsGateIn = 1 AND r.PunchTime >= '17:30:00' THEN r.LogTimestamp END) AS NightGateIn,
                MIN(CASE WHEN r.IsInternalDevice = 1 AND r.PunchTime BETWEEN '18:30:00' AND '22:00:00' THEN r.LogTimestamp END) AS NightInternalIn,
                MAX(CASE WHEN (r.IsGateOut = 1 OR r.IsInternalDevice = 1) AND r.PunchTime >= '14:00:00' THEN r.LogTimestamp END) AS AfternoonOrEveningOut
            FROM #RawPunches r
            WHERE r.PunchDate BETWEEN DATEADD(DAY, -1, @FromDate) AND @ToDate
            GROUP BY r.CleanUserCode, r.PunchDate
        ),
        NightStarts AS (
            SELECT
                d.UserCode,
                d.WorkDate,
                COALESCE(d.NightGateIn, CASE WHEN d.DayGateIn IS NULL THEN d.NightInternalIn ELSE NULL END) AS NightCheckIn
            FROM DailyPunchSummary d
            WHERE (
                    d.NightGateIn IS NOT NULL
                    AND (
                        d.DayGateIn IS NULL
                        OR (
                            d.AfternoonOrEveningOut IS NOT NULL
                            AND DATEDIFF(MINUTE, d.DayGateIn, d.NightGateIn) >= 120
                            AND d.NightGateIn >= DATEADD(MINUTE, -30, d.AfternoonOrEveningOut)
                        )
                    )
                  )
               OR (d.DayGateIn IS NULL AND d.MorningInternal IS NULL AND d.NightInternalIn IS NOT NULL)
        )
        SELECT
            n.UserCode,
            n.WorkDate,
            n.NightCheckIn,
            (
                SELECT MAX(outLog.LogTimestamp)
                FROM #RawPunches outLog
                WHERE outLog.CleanUserCode = n.UserCode
                  AND outLog.PunchDate = DATEADD(DAY, 1, n.WorkDate)
                  AND outLog.PunchTime < '12:00:00'
                  AND (outLog.IsGateOut = 1 OR outLog.IsInternalDevice = 1)
                  AND DATEDIFF(MINUTE, n.NightCheckIn, outLog.LogTimestamp) >= 120
                  AND outLog.LogTimestamp < ISNULL(
                      (
                          SELECT MIN(dayIn.LogTimestamp)
                          FROM #RawPunches dayIn
                          WHERE dayIn.CleanUserCode = n.UserCode
                            AND dayIn.PunchDate = DATEADD(DAY, 1, n.WorkDate)
                            AND dayIn.IsGateIn = 1
                            AND dayIn.PunchTime BETWEEN '05:30:00' AND '11:30:00'
                            AND EXISTS (
                                SELECT 1
                                FROM #RawPunches laterDayOut
                                WHERE laterDayOut.CleanUserCode = n.UserCode
                                  AND laterDayOut.PunchDate = DATEADD(DAY, 1, n.WorkDate)
                                  AND laterDayOut.PunchTime >= '14:00:00'
                                  AND (laterDayOut.IsGateOut = 1 OR laterDayOut.IsInternalDevice = 1)
                            )
                      ),
                      '9999-12-31'
                  )
            ) AS NightCheckOut
        INTO #NightShifts
        FROM NightStarts n
        WHERE n.NightCheckIn IS NOT NULL;

        CREATE CLUSTERED INDEX IX_NightShifts ON #NightShifts(UserCode, WorkDate);

        -- Lọc lượt quẹt hợp lệ sau khi khử lượt tan ca đêm sáng hôm sau
        IF OBJECT_ID('tempdb..#WorkWindowPunches') IS NOT NULL DROP TABLE #WorkWindowPunches;

        SELECT
            r.CleanUserCode AS UserCode,
            r.LogTimestamp,
            CASE
                WHEN r.PunchTime < '05:00:00' THEN DATEADD(DAY, -1, r.PunchDate)
                ELSE r.PunchDate
            END AS EffectiveDate,
            r.IsGateIn,
            r.IsGateOut,
            r.IsInternalDevice
        INTO #WorkWindowPunches
        FROM #RawPunches r
        WHERE NOT EXISTS (
            SELECT 1
            FROM #NightShifts prevN
            WHERE prevN.UserCode = r.CleanUserCode
              AND prevN.WorkDate = DATEADD(DAY, -1, r.PunchDate)
              AND r.PunchTime < '12:00:00'
              AND (
                  (prevN.NightCheckOut IS NOT NULL AND r.LogTimestamp <= prevN.NightCheckOut)
                  OR (prevN.NightCheckOut IS NULL AND r.PunchTime < '05:00:00')
              )
        );

        CREATE CLUSTERED INDEX IX_WorkWindowPunches ON #WorkWindowPunches(UserCode, EffectiveDate, LogTimestamp);

        -- =========================================================================
        -- 5. NẠP NGOẠI LỆ: NGHỈ PHÉP APPROVED, TĂNG CA APPROVED, THAI SẢN / CON NHỎ
        -- =========================================================================

        -- 5A. Nghỉ phép đã duyệt (hỗ trợ FULL / MORNING / AFTERNOON = 0.5 ngày)
        IF OBJECT_ID('tempdb..#ApprovedLeaves') IS NOT NULL DROP TABLE #ApprovedLeaves;

        ;WITH LeaveExpanded AS (
            SELECT
                LTRIM(RTRIM(u.UserCode)) AS UserCode,
                d.WorkDate,
                CASE
                    WHEN CAST(wr.StartDate AS DATE) = CAST(wr.EndDate AS DATE)
                         AND UPPER(LTRIM(RTRIM(ISNULL(wr.LeaveSession, N'FULL')))) IN (N'MORNING', N'AFTERNOON')
                    THEN UPPER(LTRIM(RTRIM(wr.LeaveSession)))
                    ELSE N'FULL'
                END AS LeaveSession,
                CASE
                    WHEN CAST(wr.StartDate AS DATE) = CAST(wr.EndDate AS DATE)
                         AND UPPER(LTRIM(RTRIM(ISNULL(wr.LeaveSession, N'FULL')))) IN (N'MORNING', N'AFTERNOON')
                    THEN CAST(0.5 AS DECIMAL(4,1))
                    ELSE CAST(1.0 AS DECIMAL(4,1))
                END AS LeaveDays,
                ISNULL(lt.IsPaid, 1) AS IsPaid,
                ISNULL(NULLIF(LTRIM(RTRIM(lt.LeaveTypeName)), N''), wr.RequestType) AS LeaveTypeName
            FROM dbo.HR_WorkRequests wr WITH (NOLOCK)
            INNER JOIN dbo.SYS_Users u WITH (NOLOCK) ON wr.UserId = u.UserId
            INNER JOIN #DatesInRange d
                ON d.WorkDate >= CAST(wr.StartDate AS DATE)
               AND d.WorkDate <= CAST(wr.EndDate AS DATE)
            LEFT JOIN dbo.HR_LeaveTypes lt WITH (NOLOCK)
                ON (wr.RequestType = lt.LeaveTypeCode OR wr.RequestType = lt.LeaveTypeName)
            WHERE wr.Status = 'APPROVED'
              AND UPPER(LTRIM(RTRIM(ISNULL(wr.RequestType, N'')))) NOT IN (N'OVERTIME', N'OT')
              AND LTRIM(RTRIM(ISNULL(u.UserCode, N''))) <> N''
              AND (@FilterClean IS NULL OR u.UserCode LIKE '%' + @FilterClean + '%')
        )
        SELECT
            le.UserCode,
            le.WorkDate,
            CASE
                WHEN MAX(CASE WHEN le.LeaveSession = N'FULL' THEN 1 ELSE 0 END) = 1 THEN N'FULL'
                WHEN MAX(CASE WHEN le.LeaveSession = N'MORNING' THEN 1 ELSE 0 END) = 1
                 AND MAX(CASE WHEN le.LeaveSession = N'AFTERNOON' THEN 1 ELSE 0 END) = 1 THEN N'FULL'
                WHEN MAX(CASE WHEN le.LeaveSession = N'MORNING' THEN 1 ELSE 0 END) = 1 THEN N'MORNING'
                ELSE N'AFTERNOON'
            END AS LeaveSession,
            CASE
                WHEN SUM(le.LeaveDays) >= 1.0 THEN CAST(1.0 AS DECIMAL(4,1))
                ELSE CAST(SUM(le.LeaveDays) AS DECIMAL(4,1))
            END AS LeaveDays,
            CASE
                WHEN SUM(CASE WHEN le.IsPaid = 1 THEN le.LeaveDays ELSE 0.0 END) >= 1.0 THEN CAST(1.0 AS DECIMAL(4,1))
                ELSE CAST(SUM(CASE WHEN le.IsPaid = 1 THEN le.LeaveDays ELSE 0.0 END) AS DECIMAL(4,1))
            END AS PaidLeaveUnits,
            MAX(le.LeaveTypeName) AS LeaveTypeName
        INTO #ApprovedLeaves
        FROM LeaveExpanded le
        GROUP BY le.UserCode, le.WorkDate;

        CREATE UNIQUE CLUSTERED INDEX IX_ApprovedLeaves ON #ApprovedLeaves(UserCode, WorkDate);

        -- 5B. Đơn Tăng ca đã duyệt (HR_OtRegistrations)
        IF OBJECT_ID('tempdb..#ApprovedOts') IS NOT NULL DROP TABLE #ApprovedOts;

        SELECT
            LTRIM(RTRIM(ot.UserCode)) AS UserCode,
            ot.WorkDate,
            CAST(SUM(ISNULL(ot.PlannedHours, 0.0)) AS DECIMAL(5,2)) AS ApprovedOtHours,
            MIN(ot.PlannedStartTime) AS ApprovedOtStart,
            MAX(ot.PlannedEndTime) AS ApprovedOtEnd,
            COUNT(1) AS OtRegCount
        INTO #ApprovedOts
        FROM dbo.HR_OtRegistrations ot WITH (NOLOCK)
        WHERE ot.ApprovalStatus = 'APPROVED'
          AND ISNULL(ot.UseFlag, 1) = 1
          AND ot.WorkDate BETWEEN @FromDate AND @ToDate
          AND LTRIM(RTRIM(ISNULL(ot.UserCode, N''))) <> N''
          AND (@FilterClean IS NULL OR ot.UserCode LIKE '%' + @FilterClean + '%')
        GROUP BY LTRIM(RTRIM(ot.UserCode)), ot.WorkDate;

        CREATE UNIQUE CLUSTERED INDEX IX_ApprovedOts ON #ApprovedOts(UserCode, WorkDate);

        -- 5C. Chế độ Thai sản & Nuôi con nhỏ < 12 tháng (HR_EmployeeMaternities + HR_EmployeeDependents)
        IF OBJECT_ID('tempdb..#EmpMaternity') IS NOT NULL DROP TABLE #EmpMaternity;
        CREATE TABLE #EmpMaternity (
            UserCode NVARCHAR(50) NOT NULL,
            WorkDate DATE NOT NULL,
            IsOnMaternity BIT NOT NULL,
            HasChildCareReduction BIT NOT NULL,
            PRIMARY KEY (UserCode, WorkDate)
        );

        IF OBJECT_ID(N'dbo.HR_EmployeeMaternities', N'U') IS NOT NULL
        BEGIN
            ;WITH ParsedDependentDobs AS (
                SELECT
                    dep.EmployeeId,
                    COALESCE(
                        TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dep.BirthDateText)), N'''', N''), 23),
                        TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dep.BirthDateText)), N'''', N''), 103),
                        TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dep.BirthDateText)), N'''', N''), 101)
                    ) AS ChildDob
                FROM dbo.HR_EmployeeDependents dep WITH (NOLOCK)
                WHERE dep.BirthDateText IS NOT NULL AND LTRIM(RTRIM(dep.BirthDateText)) <> N''
            ),
            MatRaw AS (
                SELECT
                    ed.UserCode,
                    d.WorkDate,
                    CASE
                        WHEN m.MaternityStartDate IS NOT NULL
                         AND d.WorkDate >= m.MaternityStartDate
                         AND (m.MaternityEndDate IS NULL OR d.WorkDate <= m.MaternityEndDate)
                        THEN 1 ELSE 0
                    END AS IsOnMaternity,
                    CASE
                        WHEN (
                            -- 1. Thai sản kết thúc (6 tháng) -> còn 6 tháng nuôi con nhỏ < 12 tháng
                            (m.MaternityEndDate IS NOT NULL
                             AND d.WorkDate > m.MaternityEndDate
                             AND d.WorkDate <= DATEADD(MONTH, 6, m.MaternityEndDate))
                            -- 2. HR khai báo khoảng chăm con nhỏ <= 13 tháng trực tiếp
                            OR (m.HasYoungChild = 1
                                AND m.ChildCareStartDate IS NOT NULL
                                AND m.ChildCareEndDate IS NOT NULL
                                AND DATEDIFF(MONTH, m.ChildCareStartDate, m.ChildCareEndDate) <= 13
                                AND d.WorkDate BETWEEN m.ChildCareStartDate AND m.ChildCareEndDate)
                            -- 3. Đang mang thai (HR tick IsPregnant)
                            OR (ISNULL(m.IsPregnant, 0) = 1)
                            -- 4. Có con < 12 tháng tuổi theo ngày sinh trên HR_EmployeeDependents
                            OR EXISTS (
                                SELECT 1 FROM ParsedDependentDobs pd
                                WHERE pd.EmployeeId = ed.EmployeeId
                                  AND pd.ChildDob IS NOT NULL
                                  AND d.WorkDate >= pd.ChildDob
                                  AND d.WorkDate < DATEADD(YEAR, 1, pd.ChildDob)
                            )
                        )
                        THEN 1 ELSE 0
                    END AS HasChildCareReduction
                FROM #EmpDivision ed
                INNER JOIN dbo.HR_EmployeeMaternities m WITH (NOLOCK)
                    ON ed.EmployeeId = m.EmployeeId AND ISNULL(m.IsCurrent, 1) = 1
                CROSS JOIN #DatesInRange d
                WHERE ed.EmployeeId IS NOT NULL
            ),
            MatFlags AS (
                SELECT
                    UserCode,
                    WorkDate,
                    MAX(IsOnMaternity) AS IsOnMaternity,
                    MAX(HasChildCareReduction) AS HasChildCareReduction
                FROM MatRaw
                GROUP BY UserCode, WorkDate
            )
            INSERT INTO #EmpMaternity (UserCode, WorkDate, IsOnMaternity, HasChildCareReduction)
            SELECT
                UserCode,
                WorkDate,
                IsOnMaternity,
                CASE WHEN IsOnMaternity = 1 THEN 0 ELSE HasChildCareReduction END
            FROM MatFlags
            WHERE IsOnMaternity = 1 OR HasChildCareReduction = 1;
        END

        -- =========================================================================
        -- 6. TỔNG HỢP TẬP (USERCODE, WORKDATE), LỊCH LÀM VIỆC, PHÂN CA & CHECK-IN/OUT
        -- =========================================================================
        IF OBJECT_ID('tempdb..#ResolvedShifts') IS NOT NULL DROP TABLE #ResolvedShifts;

        ;WITH TargetUserDates AS (
            -- Toàn bộ nhân viên đang làm việc trong kỳ (đến tối đa hôm nay để phát hiện ABSENT / HOLIDAY / MATERNITY)
            SELECT ed.UserCode, d.WorkDate
            FROM #EmpDivision ed
            CROSS JOIN #DatesInRange d
            WHERE ed.IsActiveEmp = 1
              AND d.WorkDate <= @TodayVn
              AND (ed.JoinDate IS NULL OR d.WorkDate >= ed.JoinDate)
              AND (ed.ResignDate IS NULL OR d.WorkDate <= ed.ResignDate)
            UNION
            SELECT DISTINCT w.UserCode, w.EffectiveDate AS WorkDate
            FROM #WorkWindowPunches w
            WHERE w.EffectiveDate BETWEEN @FromDate AND @ToDate
            UNION
            SELECT n.UserCode, n.WorkDate
            FROM #NightShifts n
            WHERE n.WorkDate BETWEEN @FromDate AND @ToDate
            UNION
            SELECT l.UserCode, l.WorkDate FROM #ApprovedLeaves l
            UNION
            SELECT o.UserCode, o.WorkDate FROM #ApprovedOts o
        ),
        AssignedGroupShiftsRanked AS (
            SELECT
                tud.UserCode,
                tud.WorkDate,
                g.GroupName AS ShiftGroupName,
                COALESCE(sched.ShiftId, g.ShiftId) AS AssignedShiftId,
                ws.PolicyId AS AssignedPolicyId,
                ISNULL(ws.IsOvernight, 0) AS AssignedIsOvernight,
                ROW_NUMBER() OVER (
                    PARTITION BY tud.UserCode, tud.WorkDate
                    ORDER BY m.UseFlag DESC, m.AssignedDate DESC, m.MemberId DESC
                ) AS rn
            FROM TargetUserDates tud
            INNER JOIN dbo.HR_ShiftGroupMembers m WITH (NOLOCK)
                ON tud.UserCode = LTRIM(RTRIM(m.UserCode))
               AND tud.WorkDate >= m.AssignedDate
               AND (
                   m.UseFlag = 1
                   OR (m.UnassignedDate IS NOT NULL AND tud.WorkDate < m.UnassignedDate)
               )
            INNER JOIN dbo.HR_ShiftGroups g WITH (NOLOCK)
                ON m.GroupId = g.GroupId
               AND (g.UseFlag = 1 OR (m.UnassignedDate IS NOT NULL AND tud.WorkDate < m.UnassignedDate))
            OUTER APPLY (
                SELECT TOP 1 s.ShiftId
                FROM dbo.HR_ShiftGroupSchedules s WITH (NOLOCK)
                WHERE s.GroupId = g.GroupId
                  AND s.UseFlag = 1
                  AND tud.WorkDate >= s.EffectiveFrom
                  AND (s.EffectiveTo IS NULL OR tud.WorkDate <= s.EffectiveTo)
                ORDER BY s.EffectiveFrom DESC, s.ScheduleId DESC
            ) sched
            INNER JOIN dbo.HR_WorkShifts ws WITH (NOLOCK)
                ON ws.ShiftId = COALESCE(sched.ShiftId, g.ShiftId)
               AND ws.UseFlag = 1
            WHERE sched.ShiftId IS NOT NULL
               OR (
                   NOT EXISTS (
                       SELECT 1 FROM dbo.HR_ShiftGroupSchedules anyS WITH (NOLOCK)
                       WHERE anyS.GroupId = g.GroupId AND anyS.UseFlag = 1
                   )
                   AND g.UseFlag = 1
                   AND tud.WorkDate >= g.EffectiveFrom
                   AND (g.EffectiveTo IS NULL OR tud.WorkDate <= g.EffectiveTo)
               )
        ),
        AssignedGroupShifts AS (
            SELECT UserCode, WorkDate, ShiftGroupName, AssignedShiftId, AssignedPolicyId, AssignedIsOvernight
            FROM AssignedGroupShiftsRanked
            WHERE rn = 1
        ),
        DaySummary AS (
            SELECT
                tud.UserCode,
                tud.WorkDate,
                ed.UserId,
                ed.FullName,
                COALESCE(ag.ShiftGroupName, ed.UserGroup) AS UserGroup,
                ed.IsActiveEmp,
                ed.IsProduction,
                COALESCE(ag.AssignedPolicyId, CASE WHEN ed.IsProduction = 1 THEN @ProdPolicyId ELSE @OfficePolicyId END) AS EmpPolicyId,
                ag.AssignedShiftId,
                ag.AssignedIsOvernight,
                ns.NightCheckIn,
                ns.NightCheckOut,

                MIN(CASE WHEN wp.IsGateIn = 1 AND CAST(wp.LogTimestamp AS DATE) = tud.WorkDate AND CAST(wp.LogTimestamp AS TIME(7)) BETWEEN '05:00:00' AND '14:30:00' THEN wp.LogTimestamp END) AS GateIn_Day,
                MIN(CASE WHEN wp.IsInternalDevice = 1 AND CAST(wp.LogTimestamp AS DATE) = tud.WorkDate AND CAST(wp.LogTimestamp AS TIME(7)) BETWEEN '05:30:00' AND '14:30:00' THEN wp.LogTimestamp END) AS InternalIn_Day,
                MAX(wp.LogTimestamp) AS LastPunchInDay,
                MAX(CASE WHEN (wp.IsGateOut = 1 OR wp.IsInternalDevice = 1) AND CAST(wp.LogTimestamp AS DATE) = tud.WorkDate THEN wp.LogTimestamp END) AS DayOutCandidate
            FROM TargetUserDates tud
            INNER JOIN #EmpDivision ed ON tud.UserCode = ed.UserCode
            LEFT JOIN AssignedGroupShifts ag ON tud.UserCode = ag.UserCode AND tud.WorkDate = ag.WorkDate
            LEFT JOIN #NightShifts ns ON tud.UserCode = ns.UserCode AND tud.WorkDate = ns.WorkDate
            LEFT JOIN #WorkWindowPunches wp ON tud.UserCode = wp.UserCode AND wp.EffectiveDate = tud.WorkDate
            GROUP BY
                tud.UserCode, tud.WorkDate, ed.UserId, ed.FullName, COALESCE(ag.ShiftGroupName, ed.UserGroup),
                ed.IsActiveEmp, ed.IsProduction,
                COALESCE(ag.AssignedPolicyId, CASE WHEN ed.IsProduction = 1 THEN @ProdPolicyId ELSE @OfficePolicyId END),
                ag.AssignedShiftId, ag.AssignedIsOvernight, ns.NightCheckIn, ns.NightCheckOut
        ),
        NormalizedDayCheckIn AS (
            SELECT
                ds.*,
                -- Lấy thông tin ghi đè từ HR_WorkCalendar (ưu tiên PolicyId của nhân viên -> Toàn công ty)
                cal.CalendarDayTypeDirect,
                cal.OverrideShiftId,
                cal.HolidayName,
                cal.CompensatedDate,
                CASE
                    WHEN ds.GateIn_Day IS NOT NULL AND ds.InternalIn_Day IS NOT NULL
                        THEN CASE WHEN ds.GateIn_Day <= ds.InternalIn_Day THEN ds.GateIn_Day ELSE ds.InternalIn_Day END
                    WHEN ds.GateIn_Day IS NOT NULL THEN ds.GateIn_Day
                    WHEN ds.InternalIn_Day IS NOT NULL
                         AND (
                             CAST(ds.InternalIn_Day AS TIME(7)) < '11:00:00'
                             OR DATEDIFF(MINUTE, ds.InternalIn_Day, ISNULL(ds.LastPunchInDay, ds.InternalIn_Day)) >= 15
                         )
                        THEN ds.InternalIn_Day
                    ELSE NULL
                END AS ResolvedDayIn
            FROM DaySummary ds
            OUTER APPLY (
                SELECT TOP 1
                    UPPER(LTRIM(RTRIM(hc.DayType))) AS CalendarDayTypeDirect,
                    hc.OverrideShiftId,
                    hc.HolidayName,
                    hc.CompensatedDate
                FROM dbo.HR_WorkCalendar hc WITH (NOLOCK)
                WHERE hc.UseFlag = 1
                  AND hc.CalendarDate = ds.WorkDate
                  AND (hc.PolicyId = ds.EmpPolicyId OR hc.PolicyId IS NULL)
                ORDER BY CASE WHEN hc.PolicyId IS NOT NULL THEN 0 ELSE 1 END, hc.CalendarId DESC
            ) cal
        )
        SELECT
            nd.UserCode,
            nd.UserId,
            nd.FullName,
            nd.UserGroup,
            nd.WorkDate,
            nd.IsActiveEmp,
            nd.IsProduction,
            nd.EmpPolicyId,
            nd.CalendarDayTypeDirect,
            nd.OverrideShiftId,
            nd.HolidayName,
            nd.CompensatedDate,

            -- Xác định ShiftId theo 4 tầng ưu tiên:
            --   1) OverrideShiftId từ HR_WorkCalendar
            --   2) Phân ca theo Nhóm (HR_ShiftGroups) — nếu đi ngược ca đêm/ngày vẫn khớp ca thực tế + đánh dấu IsDifferentShift
            --   3) Nhận diện theo giờ quẹt & Khối VP/SX
            --   4) Không quẹt thẻ -> ca nhóm hoặc ca ngày mặc định theo Khối
            CASE
                WHEN nd.OverrideShiftId IS NOT NULL AND EXISTS (SELECT 1 FROM #ShiftConfigs sc WHERE sc.ShiftId = nd.OverrideShiftId)
                    THEN nd.OverrideShiftId
                WHEN nd.NightCheckIn IS NOT NULL THEN
                    CASE
                        WHEN nd.AssignedShiftId IS NOT NULL AND nd.AssignedIsOvernight = 1 THEN nd.AssignedShiftId
                        WHEN @ProdNightShiftId IS NOT NULL AND nd.IsProduction = 1 AND nd.WorkDate >= @ProdNightEffectiveFrom THEN @ProdNightShiftId
                        ELSE @OfficeNightShiftId
                    END
                WHEN nd.ResolvedDayIn IS NOT NULL OR nd.DayOutCandidate IS NOT NULL THEN
                    CASE
                        WHEN nd.AssignedShiftId IS NOT NULL AND nd.AssignedIsOvernight = 0 THEN nd.AssignedShiftId
                        WHEN @ProdDayShiftId IS NOT NULL AND nd.IsProduction = 1 AND nd.WorkDate >= @ProdDayEffectiveFrom THEN @ProdDayShiftId
                        ELSE @OfficeDayShiftId
                    END
                ELSE
                    COALESCE(
                        nd.AssignedShiftId,
                        CASE
                            WHEN @ProdDayShiftId IS NOT NULL AND nd.IsProduction = 1 AND nd.WorkDate >= @ProdDayEffectiveFrom THEN @ProdDayShiftId
                            ELSE @OfficeDayShiftId
                        END
                    )
            END AS ShiftId,

            CASE
                WHEN nd.OverrideShiftId IS NULL
                 AND nd.AssignedShiftId IS NOT NULL
                 AND (
                     (nd.NightCheckIn IS NOT NULL AND nd.AssignedIsOvernight = 0)
                     OR (nd.NightCheckIn IS NULL AND (nd.ResolvedDayIn IS NOT NULL OR nd.DayOutCandidate IS NOT NULL) AND nd.AssignedIsOvernight = 1)
                 )
                THEN 1 ELSE 0
            END AS IsDifferentShift,

            CASE
                WHEN nd.NightCheckIn IS NOT NULL THEN nd.NightCheckIn
                ELSE nd.ResolvedDayIn
            END AS CheckInTime,

            CASE
                WHEN nd.NightCheckIn IS NOT NULL THEN nd.NightCheckOut
                WHEN nd.ResolvedDayIn IS NOT NULL THEN
                    CASE
                        WHEN nd.DayOutCandidate IS NOT NULL AND DATEDIFF(MINUTE, nd.ResolvedDayIn, nd.DayOutCandidate) >= 30 THEN nd.DayOutCandidate
                        ELSE NULL
                    END
                ELSE nd.DayOutCandidate
            END AS CheckOutTime
        INTO #ResolvedShifts
        FROM NormalizedDayCheckIn nd;

        -- =========================================================================
        -- 7. TÍNH CÔNG CHUẨN, OT CHẶN TRẦN, THAI SẢN, NGHỈ PHÉP NỬA NGÀY & VẮNG MẶT
        -- =========================================================================
        IF OBJECT_ID('tempdb..#CalculatedPrep') IS NOT NULL DROP TABLE #CalculatedPrep;

        ;WITH Anchors AS (
            SELECT
                r.*,
                COALESCE(sc.PolicyId, r.EmpPolicyId) AS PolicyId,
                sc.StartTime,
                sc.EndTime,
                sc.BreakStartTime,
                sc.BreakEndTime,
                ISNULL(sc.BreakMinutes, 0) AS BreakMinutes,
                ISNULL(sc.IsMealBreakPaid, 0) AS IsMealBreakPaid,
                ISNULL(sc.GracePeriodMinutes, 5) AS GracePeriodMinutes,
                ISNULL(sc.TotalWorkHours, 8.0) AS TotalWorkHours,
                ISNULL(sc.IsOvernight, 0) AS IsOvernight,

                ISNULL(em.IsOnMaternity, 0) AS IsOnMaternity,
                ISNULL(em.HasChildCareReduction, 0) AS HasChildCareReduction,
                lv.LeaveSession,
                ISNULL(lv.LeaveDays, 0.0) AS LeaveDays,
                ISNULL(lv.PaidLeaveUnits, 0.0) AS PaidLeaveUnits,
                lv.LeaveTypeName,
                ISNULL(ao.ApprovedOtHours, 0.0) AS ApprovedOtHours,
                ao.ApprovedOtStart,
                ao.ApprovedOtEnd,

                CASE
                    WHEN r.CheckInTime IS NOT NULL AND r.CheckOutTime IS NOT NULL
                    THEN DATEDIFF(MINUTE, r.CheckInTime, r.CheckOutTime)
                    ELSE 0
                END AS TotalStayMinutes,

                DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.StartTime), CAST(r.WorkDate AS DATETIME)) AS ShiftStartTimestamp,

                DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.EndTime),
                    DATEADD(DAY, CASE WHEN sc.IsOvernight = 1 THEN 1 ELSE 0 END, CAST(r.WorkDate AS DATETIME))
                ) AS ShiftEndTimestamp,

                CASE
                    WHEN sc.BreakStartTime IS NULL THEN NULL
                    WHEN sc.IsOvernight = 1 AND sc.BreakStartTime < sc.StartTime
                        THEN DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.BreakStartTime), DATEADD(DAY, 1, CAST(r.WorkDate AS DATETIME)))
                    ELSE DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.BreakStartTime), CAST(r.WorkDate AS DATETIME))
                END AS BreakStartTimestamp,

                CASE
                    WHEN sc.BreakEndTime IS NULL THEN NULL
                    WHEN sc.IsOvernight = 1 AND sc.BreakEndTime < sc.StartTime
                        THEN DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.BreakEndTime), DATEADD(DAY, 1, CAST(r.WorkDate AS DATETIME)))
                    ELSE DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(7)), sc.BreakEndTime), CAST(r.WorkDate AS DATETIME))
                END AS BreakEndTimestamp
            FROM #ResolvedShifts r
            LEFT JOIN #ShiftConfigs sc ON r.ShiftId = sc.ShiftId
            LEFT JOIN #EmpMaternity em ON r.UserCode = em.UserCode AND r.WorkDate = em.WorkDate
            LEFT JOIN #ApprovedLeaves lv ON r.UserCode = lv.UserCode AND r.WorkDate = lv.WorkDate
            LEFT JOIN #ApprovedOts ao ON r.UserCode = ao.UserCode AND r.WorkDate = ao.WorkDate
        ),
        EnrichedCalendar AS (
            SELECT
                a.*,
                -- Xác định CalendarDayType: Lịch trực tiếp -> Ngày đi làm bù cho COMPENSATORY_OFF -> WeekendDays của Policy
                COALESCE(
                    a.CalendarDayTypeDirect,
                    CASE
                        WHEN EXISTS (
                            SELECT 1 FROM dbo.HR_WorkCalendar comp WITH (NOLOCK)
                            WHERE comp.UseFlag = 1
                              AND UPPER(LTRIM(RTRIM(comp.DayType))) = 'COMPENSATORY_OFF'
                              AND comp.CompensatedDate = a.WorkDate
                              AND (comp.PolicyId IS NULL OR comp.PolicyId = a.PolicyId)
                        ) THEN 'COMPENSATED_WORKDAY'
                        ELSE NULL
                    END,
                    CASE
                        WHEN EXISTS (
                            SELECT 1 FROM dbo.HR_WorkPolicies wp WITH (NOLOCK)
                            CROSS APPLY (
                                SELECT
                                    ',' + REPLACE(UPPER(ISNULL(NULLIF(LTRIM(RTRIM(wp.WeekendDays)), ''), 'SAT,SUN')), ' ', '') + ',' AS WkNorm,
                                    ((DATEDIFF(DAY, '19000101', a.WorkDate) % 7) + 1) AS IsoDow
                            ) wd
                            WHERE wp.PolicyId = a.PolicyId
                              AND (
                                  CHARINDEX(
                                      ',' + CASE wd.IsoDow
                                          WHEN 1 THEN 'MON'
                                          WHEN 2 THEN 'TUE'
                                          WHEN 3 THEN 'WED'
                                          WHEN 4 THEN 'THU'
                                          WHEN 5 THEN 'FRI'
                                          WHEN 6 THEN 'SAT'
                                          ELSE 'SUN'
                                      END + ',',
                                      wd.WkNorm
                                  ) > 0
                                  OR CHARINDEX(',' + CAST(wd.IsoDow AS VARCHAR(2)) + ',', wd.WkNorm) > 0
                              )
                        ) THEN 'WEEKEND'
                        ELSE 'WEEKDAY'
                    END
                ) AS CalendarDayType,

                CASE
                    WHEN a.CalendarDayTypeDirect = 'COMPENSATORY_OFF'
                     AND a.CompensatedDate IS NOT NULL
                     AND EXISTS (
                         SELECT 1 FROM dbo.HR_WorkCalendar origHol WITH (NOLOCK)
                         WHERE origHol.UseFlag = 1
                           AND origHol.CalendarDate = a.CompensatedDate
                           AND UPPER(LTRIM(RTRIM(origHol.DayType))) = 'HOLIDAY'
                           AND (origHol.PolicyId IS NULL OR origHol.PolicyId = a.PolicyId)
                     )
                    THEN 1 ELSE 0
                END AS IsHolidayCompOff,

                CASE
                    WHEN a.CalendarDayTypeDirect = 'HOLIDAY'
                     AND EXISTS (
                         SELECT 1 FROM dbo.HR_WorkCalendar comp WITH (NOLOCK)
                         WHERE comp.UseFlag = 1
                           AND UPPER(LTRIM(RTRIM(comp.DayType))) = 'COMPENSATORY_OFF'
                           AND comp.CompensatedDate = a.WorkDate
                           AND (comp.PolicyId IS NULL OR comp.PolicyId = a.PolicyId)
                     )
                    THEN 1 ELSE 0
                END AS IsHolidayReplacedByCompOff,

                -- Nới giờ về sớm 60 phút cho nữ nuôi con nhỏ < 12 tháng / mang thai
                CASE
                    WHEN a.HasChildCareReduction = 1 AND a.ShiftEndTimestamp IS NOT NULL
                    THEN DATEADD(MINUTE, -60, a.ShiftEndTimestamp)
                    ELSE a.ShiftEndTimestamp
                END AS EffectiveShiftEndTimestamp,

                -- Nới thời hạn đang trong ca / tăng ca chống cảnh báo thiếu quẹt ra giả (VD 18:30-21:00)
                CASE
                    WHEN a.ApprovedOtEnd IS NOT NULL AND a.ShiftEndTimestamp IS NOT NULL AND a.ApprovedOtEnd > a.ShiftEndTimestamp
                    THEN DATEADD(HOUR, 1, a.ApprovedOtEnd)
                    WHEN a.ShiftEndTimestamp IS NOT NULL
                    THEN DATEADD(HOUR, 4, a.ShiftEndTimestamp)
                    ELSE NULL
                END AS ProgressDeadline
            FROM Anchors a
        ),
        Enriched AS (
            SELECT
                ec.*,
                CASE
                    WHEN ec.CalendarDayType = 'COMPENSATED_WORKDAY' THEN 'WEEKDAY'
                    WHEN ec.CalendarDayType IN ('COMPENSATORY_OFF', 'COMPANY_OFF') THEN 'WEEKEND'
                    ELSE ec.CalendarDayType
                END AS DayType,

                CASE
                    WHEN ec.EffectiveShiftEndTimestamp IS NULL THEN NULL
                    WHEN ec.ShiftId = @OfficeNightShiftId THEN DATEADD(MINUTE, -36, ec.EffectiveShiftEndTimestamp)
                    ELSE DATEADD(MINUTE, -30, ec.EffectiveShiftEndTimestamp)
                END AS EarlyLeaveCutoff,

                -- Thời điểm bắt đầu/kết thúc kiểm tra trễ/sớm theo nghỉ nửa ngày (không tính trễ/sớm vào ngày nghỉ cuối tuần/Lễ)
                CASE
                    WHEN ec.CalendarDayType IN ('WEEKEND', 'HOLIDAY', 'COMPENSATORY_OFF', 'COMPANY_OFF') THEN 0
                    WHEN ec.CheckInTime IS NULL THEN 0
                    WHEN ec.LeaveSession = N'MORNING' THEN
                        CASE
                            WHEN DATEDIFF(MINUTE, ISNULL(ec.BreakEndTimestamp, DATEADD(HOUR, 5, ec.ShiftStartTimestamp)), ec.CheckInTime) > ec.GracePeriodMinutes
                            THEN DATEDIFF(MINUTE, ISNULL(ec.BreakEndTimestamp, DATEADD(HOUR, 5, ec.ShiftStartTimestamp)), ec.CheckInTime)
                            ELSE 0
                        END
                    WHEN ec.LeaveSession = N'FULL' THEN 0
                    WHEN ec.ShiftStartTimestamp IS NOT NULL AND DATEDIFF(MINUTE, ec.ShiftStartTimestamp, ec.CheckInTime) > ec.GracePeriodMinutes
                        THEN DATEDIFF(MINUTE, ec.ShiftStartTimestamp, ec.CheckInTime)
                    ELSE 0
                END AS LateMinutes,

                CASE
                    WHEN ec.CalendarDayType IN ('WEEKEND', 'HOLIDAY', 'COMPENSATORY_OFF', 'COMPANY_OFF') THEN 0
                    WHEN ec.CheckOutTime IS NULL THEN 0
                    WHEN ec.LeaveSession = N'FULL' THEN 0
                    WHEN ec.LeaveSession = N'AFTERNOON' THEN
                        CASE
                            WHEN ec.BreakStartTimestamp IS NOT NULL AND ec.CheckOutTime < ec.BreakStartTimestamp
                            THEN DATEDIFF(MINUTE, ec.CheckOutTime, ec.BreakStartTimestamp)
                            ELSE 0
                        END
                    WHEN ec.EffectiveShiftEndTimestamp IS NOT NULL AND ec.CheckOutTime < ec.EffectiveShiftEndTimestamp
                        THEN DATEDIFF(MINUTE, ec.CheckOutTime, ec.EffectiveShiftEndTimestamp)
                    ELSE 0
                END AS EarlyMinutes,

                -- Khấu trừ giờ ăn cơm không hưởng lương khi đi làm Cuối tuần / Lễ xuyên qua giờ nghỉ
                CASE
                    WHEN ec.CheckInTime IS NOT NULL AND ec.CheckOutTime IS NOT NULL
                     AND ec.BreakMinutes > 0 AND ec.IsMealBreakPaid = 0
                     AND ec.BreakStartTimestamp IS NOT NULL AND ec.BreakEndTimestamp IS NOT NULL
                     AND ec.CheckInTime < ec.BreakStartTimestamp AND ec.CheckOutTime > ec.BreakEndTimestamp
                    THEN ec.BreakMinutes
                    ELSE 0
                END AS UnpaidBreakDeductionMinutes,

                CASE
                    WHEN ec.CheckInTime IS NOT NULL AND ec.CheckOutTime IS NOT NULL AND ec.ShiftEndTimestamp IS NOT NULL
                    THEN DATEDIFF(MINUTE, ec.ShiftEndTimestamp, ec.CheckOutTime)
                    ELSE 0
                END AS OvertimeMinutesAfterShift,

                CASE
                    WHEN ec.ShiftId > 0
                     AND ec.CheckInTime IS NOT NULL
                     AND ec.CheckOutTime IS NULL
                     AND ec.ProgressDeadline IS NOT NULL
                     AND @NowVn < ec.ProgressDeadline
                    THEN 1 ELSE 0
                END AS IsShiftInProgress
            FROM EnrichedCalendar ec
        ),
        WithMetrics AS (
            SELECT
                e.*,
                -- Công đi làm thực tế nửa buổi (dùng khi có đơn nghỉ phép 0.5 ngày MORNING/AFTERNOON)
                CASE
                    WHEN e.LeaveSession = N'MORNING' THEN
                        CASE
                            WHEN e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL
                             AND e.TotalStayMinutes >= 180
                             AND (e.EarlyLeaveCutoff IS NULL OR e.CheckOutTime >= e.EarlyLeaveCutoff)
                            THEN CAST(0.5 AS DECIMAL(4,1))
                            ELSE CAST(0.0 AS DECIMAL(4,1))
                        END
                    WHEN e.LeaveSession = N'AFTERNOON' THEN
                        CASE
                            WHEN e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL
                             AND e.TotalStayMinutes >= 180
                             AND (e.BreakStartTimestamp IS NULL OR e.CheckOutTime >= DATEADD(MINUTE, -30, e.BreakStartTimestamp))
                            THEN CAST(0.5 AS DECIMAL(4,1))
                            ELSE CAST(0.0 AS DECIMAL(4,1))
                        END
                    ELSE CAST(0.0 AS DECIMAL(4,1))
                END AS ActualHalfDayUnits,

                -- Giờ OT thực tế từ máy chấm công (trước chặn trần):
                --   WEEKEND/HOLIDAY: trừ UnpaidBreakDeductionMinutes (giờ ăn trưa không hưởng lương);
                --     nếu làm đủ/vượt giờ chuẩn ca (VD Office 576p = 9.6h, Prod 480p = 8.0h) giữ nguyên phần chuẩn để không hụt bởi FLOOR(/10)
                --   WEEKDAY: CheckOutTime - ShiftEndTimestamp (chuẩn)
                CASE
                    WHEN e.ShiftId > 0 AND e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL
                     AND e.DayType IN ('WEEKEND', 'HOLIDAY')
                     AND (e.TotalStayMinutes - e.UnpaidBreakDeductionMinutes) >= 30
                    THEN
                        CASE
                            WHEN e.TotalWorkHours > 0
                             AND (e.TotalStayMinutes - e.UnpaidBreakDeductionMinutes) >= CAST(ROUND(e.TotalWorkHours * 60.0, 0) AS INT)
                            THEN CAST(
                                e.TotalWorkHours
                                + ROUND((FLOOR(((e.TotalStayMinutes - e.UnpaidBreakDeductionMinutes) - CAST(ROUND(e.TotalWorkHours * 60.0, 0) AS INT)) / 10.0) * 10.0) / 60.0, 1)
                                AS DECIMAL(4,1)
                            )
                            ELSE CAST(ROUND((FLOOR((e.TotalStayMinutes - e.UnpaidBreakDeductionMinutes) / 10.0) * 10.0) / 60.0, 1) AS DECIMAL(4,1))
                        END
                    WHEN e.ShiftId > 0 AND e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL
                     AND e.DayType = 'WEEKDAY'
                     AND e.OvertimeMinutesAfterShift >= 30
                    THEN CAST(ROUND((FLOOR(e.OvertimeMinutesAfterShift / 10.0) * 10.0) / 60.0, 1) AS DECIMAL(4,1))
                    ELSE CAST(0.0 AS DECIMAL(4,1))
                END AS RawOtHours
            FROM Enriched e
        )
        SELECT
            m.*,
            -- Cây ưu tiên tính WorkUnits (công chuẩn)
            CASE
                WHEN m.IsOnMaternity = 1 THEN CAST(0.0 AS DECIMAL(4,1))
                WHEN m.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') AND m.IsHolidayReplacedByCompOff = 0 THEN CAST(1.0 AS DECIMAL(4,1))
                WHEN m.CalendarDayType = 'COMPENSATORY_OFF' AND m.IsHolidayCompOff = 1 THEN CAST(1.0 AS DECIMAL(4,1))
                WHEN m.DayType = 'WEEKEND' THEN CAST(0.0 AS DECIMAL(4,1))
                -- Nghỉ phép cả ngày (FULL)
                WHEN m.LeaveSession = N'FULL' AND m.LeaveDays >= 1.0 THEN m.PaidLeaveUnits
                -- Nghỉ phép nửa ngày (MORNING / AFTERNOON) + công đi làm nửa buổi còn lại
                WHEN m.LeaveSession IN (N'MORNING', N'AFTERNOON') THEN
                    CASE
                        WHEN m.IsShiftInProgress = 1 THEN m.PaidLeaveUnits
                        WHEN (m.PaidLeaveUnits + m.ActualHalfDayUnits) >= 1.0 THEN CAST(1.0 AS DECIMAL(4,1))
                        ELSE CAST(m.PaidLeaveUnits + m.ActualHalfDayUnits AS DECIMAL(4,1))
                    END
                -- Đi làm ngày thường (không đơn phép)
                WHEN m.CheckInTime IS NULL AND m.CheckOutTime IS NULL THEN CAST(0.0 AS DECIMAL(4,1))
                WHEN m.IsShiftInProgress = 1 THEN CAST(0.0 AS DECIMAL(4,1))
                WHEN m.CheckInTime IS NULL OR m.CheckOutTime IS NULL THEN CAST(0.5 AS DECIMAL(4,1))
                WHEN (m.BreakStartTimestamp IS NOT NULL AND m.CheckOutTime < m.BreakStartTimestamp)
                  OR m.TotalStayMinutes < CASE WHEN m.HasChildCareReduction = 1 THEN 180 ELSE 240 END
                    THEN CAST(0.0 AS DECIMAL(4,1))
                WHEN m.EarlyLeaveCutoff IS NOT NULL AND m.CheckOutTime < m.EarlyLeaveCutoff THEN CAST(0.5 AS DECIMAL(4,1))
                ELSE CAST(1.0 AS DECIMAL(4,1))
            END AS WorkUnits,

            -- CHÍNH SÁCH OT ĐÃ CHỐT: Bắt buộc có đơn APPROVED & chặn trần MIN(RawOtHours, ApprovedOtHours)
            CASE
                WHEN m.ApprovedOtHours > 0 AND m.RawOtHours > 0 THEN
                    CAST(CASE WHEN m.RawOtHours <= m.ApprovedOtHours THEN m.RawOtHours ELSE m.ApprovedOtHours END AS DECIMAL(4,1))
                ELSE CAST(0.0 AS DECIMAL(4,1))
            END AS OtHours,

            -- Xác định các dòng hợp lệ cần lưu vào HR_WorkSummary (lọc bỏ ngày cuối tuần không đi làm)
            CASE
                WHEN m.CheckInTime IS NOT NULL OR m.CheckOutTime IS NOT NULL THEN 1
                WHEN m.IsOnMaternity = 1 AND (m.DayType = 'WEEKDAY' OR m.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF')) THEN 1
                WHEN m.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') AND m.IsHolidayReplacedByCompOff = 0 THEN 1
                WHEN m.CalendarDayType = 'COMPENSATORY_OFF' THEN 1
                WHEN m.LeaveDays > 0 AND m.DayType = 'WEEKDAY' THEN 1
                WHEN m.IsActiveEmp = 1
                 AND m.DayType = 'WEEKDAY'
                 AND m.CalendarDayType NOT IN ('HOLIDAY', 'COMPANY_OFF', 'COMPENSATORY_OFF')
                 AND (m.WorkDate < @TodayVn OR (m.ShiftEndTimestamp IS NOT NULL AND @NowVn >= m.ShiftEndTimestamp))
                THEN 1
                ELSE 0
            END AS ShouldIncludeRow
        INTO #CalculatedPrep
        FROM WithMetrics m;

        IF OBJECT_ID('tempdb..#CalculatedResults') IS NOT NULL DROP TABLE #CalculatedResults;

        SELECT
            c.UserCode,
            c.UserId,
            c.FullName,
            c.UserGroup,
            c.WorkDate,
            CASE WHEN c.ShiftId = 0 THEN @OfficeDayShiftId ELSE c.ShiftId END AS ShiftId,
            c.PolicyId,
            c.DayType,
            c.CalendarDayType,
            c.ShiftEndTimestamp,
            c.BreakStartTimestamp,
            c.BreakEndTimestamp,
            c.UnpaidBreakDeductionMinutes,
            c.CheckInTime,
            c.CheckOutTime,
            c.LateMinutes,
            c.EarlyMinutes,
            c.WorkUnits,
            c.RawOtHours,
            c.OtHours,
            c.ApprovedOtHours,
            c.ApprovedOtStart,
            c.ApprovedOtEnd,

            -- Cờ cảnh báo IsWarning
            CASE
                WHEN c.IsOnMaternity = 1 THEN 0
                WHEN c.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') AND c.IsHolidayReplacedByCompOff = 0 AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL THEN 0
                WHEN c.CalendarDayType = 'COMPENSATORY_OFF' AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL THEN 0
                WHEN c.LeaveSession = N'FULL' AND c.LeaveDays >= 1.0 THEN 0
                WHEN c.LeaveSession IN (N'MORNING', N'AFTERNOON') THEN
                    CASE
                        WHEN c.IsShiftInProgress = 1 THEN CASE WHEN c.LateMinutes > 0 THEN 1 ELSE 0 END
                        WHEN c.CheckInTime IS NULL OR c.CheckOutTime IS NULL OR c.ActualHalfDayUnits < 0.5 OR c.LateMinutes > 0 THEN 1
                        ELSE 0
                    END
                WHEN c.IsShiftInProgress = 1 THEN CASE WHEN c.LateMinutes > 0 THEN 1 ELSE 0 END
                WHEN c.CheckInTime IS NULL AND c.CheckOutTime IS NULL AND c.DayType = 'WEEKDAY' THEN 1 -- ABSENT
                WHEN c.ShiftId = 0
                  OR c.CheckInTime IS NULL
                  OR c.CheckOutTime IS NULL
                  OR (c.DayType = 'WEEKDAY' AND c.WorkUnits < 1.0)
                  OR (c.DayType = 'WEEKDAY' AND c.LateMinutes > 0)
                THEN 1 ELSE 0
            END AS IsWarning,

            -- Ghi chú / Lý do chi tiết (WarningReason & Comment)
            LTRIM(RTRIM(
                CASE
                    WHEN c.IsOnMaternity = 1
                        THEN N'Nghỉ chế độ thai sản'
                    WHEN c.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') AND c.IsHolidayReplacedByCompOff = 0 AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL
                        THEN ISNULL(NULLIF(LTRIM(RTRIM(c.HolidayName)), N''), CASE WHEN c.CalendarDayType = 'HOLIDAY' THEN N'Nghỉ Lễ hưởng nguyên lương' ELSE N'Nghỉ công ty hưởng lương' END)
                    WHEN c.CalendarDayType = 'COMPENSATORY_OFF' AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL
                        THEN ISNULL(
                            NULLIF(LTRIM(RTRIM(c.HolidayName)), N''),
                            CASE WHEN c.CompensatedDate IS NOT NULL
                                THEN N'Nghỉ bù cho ngày ' + CONVERT(VARCHAR(10), c.CompensatedDate, 103) + CASE WHEN c.IsHolidayCompOff = 1 THEN N' (hưởng nguyên lương)' ELSE N' (coi như nghỉ cuối tuần)' END
                                ELSE N'Nghỉ bù theo lịch công ty'
                            END
                        )
                    WHEN c.LeaveSession = N'FULL' AND c.LeaveDays >= 1.0
                        THEN N'Nghỉ phép: ' + ISNULL(c.LeaveTypeName, N'Nghỉ phép') + CASE WHEN c.PaidLeaveUnits > 0 THEN N' (hưởng lương)' ELSE N' (không lương)' END
                    WHEN c.LeaveSession IN (N'MORNING', N'AFTERNOON')
                        THEN N'Nghỉ ' + CASE WHEN c.LeaveSession = N'MORNING' THEN N'buổi sáng' ELSE N'buổi chiều' END
                             + N' (' + ISNULL(c.LeaveTypeName, N'Phép') + N')'
                             + CASE
                                 WHEN c.IsShiftInProgress = 1 THEN N' · Đang làm nửa ca còn lại'
                                 WHEN c.CheckInTime IS NULL AND c.CheckOutTime IS NULL THEN N' · Thiếu chấm công nửa buổi còn lại'
                                 WHEN c.CheckInTime IS NULL OR c.CheckOutTime IS NULL THEN N' · Thiếu 1 lượt quẹt nửa buổi còn lại'
                                 WHEN c.ActualHalfDayUnits < 0.5 THEN N' · Không đủ giờ nửa buổi còn lại'
                                 WHEN c.LateMinutes > 0 THEN N' · Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N'p'
                                 ELSE N' · Đủ công nửa buổi còn lại'
                               END
                    WHEN c.IsShiftInProgress = 1 THEN
                        CASE
                            WHEN c.LateMinutes > 0
                                THEN N'Đang trong ca - Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N' phút (' + CONVERT(VARCHAR(8), c.CheckInTime, 108) + N')'
                            WHEN c.ApprovedOtHours > 0 AND @NowVn >= c.ShiftEndTimestamp
                                THEN N'Đang tăng ca (đơn duyệt ' + CAST(c.ApprovedOtHours AS NVARCHAR(10)) + N'h) - Chờ quẹt ra'
                            ELSE N'Đã chấm công vào ca - Chờ quẹt ra cuối ngày'
                        END
                    WHEN c.CheckInTime IS NULL AND c.CheckOutTime IS NULL AND c.DayType = 'WEEKDAY'
                        THEN N'Vắng mặt không phép (Không có dữ liệu quẹt thẻ và đơn nghỉ)'
                    WHEN c.ShiftId = 0 THEN N'Không xác định được ca làm việc - Cần HR sửa tay'
                    WHEN c.CheckInTime IS NULL THEN N'Thiếu quẹt thẻ đầu ca (Missed Check-In) - Cần HR duyệt'
                    WHEN c.CheckOutTime IS NULL THEN N'Thiếu quẹt thẻ lúc về (Missed Check-Out) - Cần HR duyệt'
                    WHEN c.CalendarDayType = 'COMPENSATED_WORKDAY' THEN
                        CASE
                            WHEN c.LateMinutes > 0 THEN N'Đi làm T7/CN hoán đổi ngày nghỉ bù - Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N'p'
                            ELSE N'Đi làm T7/CN hoán đổi ngày nghỉ bù - Tính công chuẩn'
                        END
                    WHEN c.DayType IN ('WEEKEND', 'HOLIDAY') THEN
                        N'Đi làm ngày ' + CASE c.CalendarDayType
                            WHEN 'HOLIDAY' THEN N'Lễ'
                            WHEN 'COMPENSATORY_OFF' THEN N'Nghỉ bù'
                            WHEN 'COMPANY_OFF' THEN N'Nghỉ công ty'
                            ELSE N'Cuối tuần'
                        END
                        + CASE
                            WHEN c.OtHours > 0 THEN N' - OT duyệt ' + CAST(c.OtHours AS NVARCHAR(10)) + N'h (thực tế ' + CAST(c.RawOtHours AS NVARCHAR(10)) + N'h)'
                            WHEN c.RawOtHours > 0 THEN N' - Quẹt thực tế ' + CAST(c.RawOtHours AS NVARCHAR(10)) + N'h (chưa có đơn OT duyệt)'
                            ELSE N' - Chưa đủ 30p OT'
                          END
                    WHEN c.WorkUnits = 0.0
                        THEN N'Về sớm trước giờ ăn cơm hoặc ở dưới chuẩn tối thiểu (' + CONVERT(VARCHAR(8), c.CheckOutTime, 108) + N') - Tính 0 công'
                    WHEN c.WorkUnits = 0.5
                        THEN N'Về sớm ' + CASE WHEN c.IsOvernight = 1 THEN N'ca đêm ' ELSE N'ca ngày ' END
                             + N'(' + CONVERT(VARCHAR(8), c.CheckOutTime, 108) + N', sớm ' + CAST(c.EarlyMinutes AS NVARCHAR(10)) + N'p) - Tính 0.5 công'
                    WHEN c.LateMinutes > 0
                        THEN N'Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N' phút (' + CONVERT(VARCHAR(8), c.CheckInTime, 108) + N')'
                    ELSE N'Khớp ca chuẩn xác'
                END
                + CASE WHEN c.HasChildCareReduction = 1 AND c.CheckInTime IS NOT NULL THEN N' [Chế độ con nhỏ -60p]' ELSE N'' END
                + CASE WHEN c.IsDifferentShift = 1 THEN N' [Đi khác ca phân nhóm]' ELSE N'' END
                + CASE
                    WHEN c.DayType = 'WEEKDAY' AND c.RawOtHours > 0 AND c.ApprovedOtHours = 0
                        THEN N' [Ở lại +' + CAST(c.RawOtHours AS NVARCHAR(10)) + N'h, chưa có đơn OT duyệt]'
                    WHEN c.DayType = 'WEEKDAY' AND c.ApprovedOtHours > 0 AND c.RawOtHours > c.ApprovedOtHours
                        THEN N' [OT chặn trần ' + CAST(c.OtHours AS NVARCHAR(10)) + N'h / thực tế ' + CAST(c.RawOtHours AS NVARCHAR(10)) + N'h]'
                    ELSE N''
                  END
            )) AS WarningReason,

            -- Trạng thái chuẩn hóa Status
            CASE
                WHEN c.IsOnMaternity = 1 THEN N'MATERNITY'
                WHEN c.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') AND c.IsHolidayReplacedByCompOff = 0 AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL
                    THEN c.CalendarDayType
                WHEN c.CalendarDayType = 'COMPENSATORY_OFF' AND c.CheckInTime IS NULL AND c.CheckOutTime IS NULL
                    THEN N'COMPENSATORY_OFF'
                WHEN c.LeaveSession = N'FULL' AND c.LeaveDays >= 1.0 THEN N'LEAVE'
                WHEN c.LeaveSession IN (N'MORNING', N'AFTERNOON') THEN
                    CASE
                        WHEN c.IsShiftInProgress = 1 THEN CASE WHEN c.LateMinutes > 0 THEN N'LATE' ELSE N'PRESENT' END
                        WHEN c.CheckInTime IS NULL OR c.CheckOutTime IS NULL THEN N'Pending_Review'
                        WHEN c.LateMinutes > 0 THEN N'LATE'
                        ELSE N'LEAVE'
                    END
                WHEN c.IsShiftInProgress = 1 THEN
                    CASE WHEN c.LateMinutes > 0 THEN N'LATE' ELSE N'PRESENT' END
                WHEN c.CheckInTime IS NULL AND c.CheckOutTime IS NULL AND c.DayType = 'WEEKDAY'
                    THEN N'ABSENT'
                WHEN c.ShiftId = 0 OR c.CheckInTime IS NULL OR c.CheckOutTime IS NULL OR (c.DayType = 'WEEKDAY' AND c.WorkUnits = 0.0)
                    THEN N'Pending_Review'
                WHEN c.DayType IN ('WEEKEND', 'HOLIDAY') THEN N'OT_' + c.DayType
                WHEN c.WorkUnits = 0.5 THEN N'EARLY'
                WHEN c.LateMinutes > 0 THEN N'LATE'
                ELSE N'PUNCTUAL'
            END AS Status
        INTO #CalculatedResults
        FROM #CalculatedPrep c
        WHERE c.ShouldIncludeRow = 1;

        CREATE UNIQUE CLUSTERED INDEX IX_CalculatedResults ON #CalculatedResults(UserCode, WorkDate);

        -- =========================================================================
        -- 8. MERGE NGUYÊN TỬ VÀO dbo.HR_WorkSummary (BẢO VỆ TUYỆT ĐỐI IsManualLocked = 1)
        -- =========================================================================
        MERGE INTO dbo.HR_WorkSummary AS target
        USING #CalculatedResults AS source
        ON (target.UserCode = source.UserCode AND target.WorkDate = source.WorkDate)

        WHEN MATCHED AND ISNULL(target.IsManualLocked, 0) = 0 THEN
            UPDATE SET
                target.UserId        = COALESCE(source.UserId, target.UserId),
                target.FullName      = ISNULL(source.FullName, target.FullName),
                target.UserGroup     = ISNULL(source.UserGroup, target.UserGroup),
                target.ShiftId       = source.ShiftId,
                target.CheckInTime   = source.CheckInTime,
                target.CheckOutTime  = source.CheckOutTime,
                target.LateMinutes   = source.LateMinutes,
                target.EarlyMinutes  = source.EarlyMinutes,
                target.WorkUnits     = source.WorkUnits,
                target.OtHours       = source.OtHours,
                target.RawOtHours    = source.RawOtHours,
                target.Status        = source.Status,
                target.Comment       = source.WarningReason,
                target.IsWarning     = source.IsWarning,
                target.WarningReason = source.WarningReason,
                target.CreatedAt     = GETUTCDATE()

        WHEN NOT MATCHED THEN
            INSERT (
                UserId, UserCode, FullName, UserGroup, WorkDate, ShiftId,
                CheckInTime, CheckOutTime, LateMinutes, EarlyMinutes,
                WorkUnits, OtHours, RawOtHours, Status, Comment, IsWarning, WarningReason,
                IsManualLocked, CreatedAt
            )
            VALUES (
                source.UserId, source.UserCode, source.FullName, source.UserGroup, source.WorkDate, source.ShiftId,
                source.CheckInTime, source.CheckOutTime, source.LateMinutes, source.EarlyMinutes,
                source.WorkUnits, source.OtHours, source.RawOtHours, source.Status, source.WarningReason,
                source.IsWarning, source.WarningReason,
                0, GETUTCDATE()
            );

        -- Dọn sạch các dòng mồ côi CHƯA KHÓA trong kỳ (VD: dòng tạm SCHEDULED khi đơn OT bị hủy hoặc log quẹt bị xóa)
        DELETE ws
        FROM dbo.HR_WorkSummary ws
        WHERE ws.WorkDate BETWEEN @FromDate AND @ToDate
          AND (@FilterClean IS NULL OR ws.UserCode LIKE '%' + @FilterClean + '%')
          AND ISNULL(ws.IsManualLocked, 0) = 0
          AND NOT EXISTS (
              SELECT 1 FROM #CalculatedResults cr
              WHERE cr.UserCode = ws.UserCode AND cr.WorkDate = ws.WorkDate
          );

        -- =========================================================================
        -- 9. GHI NGƯỢC ActualHours VỀ BẢNG dbo.HR_OtRegistrations (ĐƠN APPROVED)
        -- =========================================================================
        IF OBJECT_ID(N'dbo.HR_OtRegistrations', N'U') IS NOT NULL
        BEGIN
            ;WITH OtRegStats AS (
                SELECT
                    ot.RegistrationId,
                    ot.UserCode,
                    ot.WorkDate,
                    ot.PlannedHours,
                    ot.PlannedStartTime,
                    ot.PlannedEndTime,
                    COUNT(1) OVER (PARTITION BY ot.UserCode, ot.WorkDate) AS DailyCount,
                    cr.CheckInTime,
                    cr.CheckOutTime,
                    cr.ShiftEndTimestamp,
                    cr.DayType,
                    cr.UnpaidBreakDeductionMinutes,
                    ISNULL(cr.RawOtHours, 0.0) AS DailyRawOtHours
                FROM dbo.HR_OtRegistrations ot WITH (NOLOCK)
                LEFT JOIN #CalculatedResults cr
                    ON LTRIM(RTRIM(ot.UserCode)) = cr.UserCode
                   AND ot.WorkDate = cr.WorkDate
                WHERE ot.ApprovalStatus = 'APPROVED'
                  AND ISNULL(ot.UseFlag, 1) = 1
                  AND ot.WorkDate BETWEEN @FromDate AND @ToDate
                  AND (@FilterClean IS NULL OR ot.UserCode LIKE '%' + @FilterClean + '%')
            )
            UPDATE ot
            SET ot.ActualHours = CASE
                WHEN s.CheckInTime IS NULL OR s.CheckOutTime IS NULL THEN CAST(0.0 AS DECIMAL(4,1))
                WHEN s.DailyCount = 1 THEN CAST(s.DailyRawOtHours AS DECIMAL(4,1))
                ELSE
                    -- Nếu cùng 1 ngày có nhiều đơn OT, tính theo phần giao thực tế với khung PlannedStart..PlannedEnd
                    CASE
                        WHEN s.PlannedStartTime IS NOT NULL AND s.PlannedEndTime IS NOT NULL
                             AND s.CheckOutTime > s.PlannedStartTime
                             AND (CASE WHEN s.DayType IN ('WEEKEND', 'HOLIDAY') THEN s.CheckInTime ELSE ISNULL(s.ShiftEndTimestamp, s.CheckInTime) END) < s.PlannedEndTime
                        THEN CAST(ROUND(
                            (FLOOR(
                                DATEDIFF(
                                    MINUTE,
                                    CASE WHEN (CASE WHEN s.DayType IN ('WEEKEND', 'HOLIDAY') THEN s.CheckInTime ELSE ISNULL(s.ShiftEndTimestamp, s.CheckInTime) END) > s.PlannedStartTime
                                         THEN (CASE WHEN s.DayType IN ('WEEKEND', 'HOLIDAY') THEN s.CheckInTime ELSE ISNULL(s.ShiftEndTimestamp, s.CheckInTime) END)
                                         ELSE s.PlannedStartTime END,
                                    CASE WHEN s.CheckOutTime < s.PlannedEndTime THEN s.CheckOutTime ELSE s.PlannedEndTime END
                                ) / 10.0
                            ) * 10.0) / 60.0, 1) AS DECIMAL(4,1))
                        ELSE CAST(0.0 AS DECIMAL(4,1))
                    END
            END
            FROM dbo.HR_OtRegistrations ot
            INNER JOIN OtRegStats s ON ot.RegistrationId = s.RegistrationId;
        END

        -- =========================================================================
        -- 10. TÁCH CHI TIẾT GIỜ OT THEO HỆ SỐ % VÀO HR_WorkSummaryOtDetails
        --     Đảm bảo:
        --       - Không ghi đè ngày có IsManualLocked = 1
        --       - Trừ UnpaidBreakDeductionMinutes (giờ ăn trưa) trên ngày Cuối tuần/Lễ
        --       - Tổng SUM(OtDetails.OtHours) luôn khớp <= HR_WorkSummary.OtHours (đã chặn trần)
        -- =========================================================================
        IF OBJECT_ID(N'dbo.HR_WorkSummaryOtDetails', N'U') IS NOT NULL
           AND OBJECT_ID(N'dbo.HR_OtRateRules', N'U') IS NOT NULL
        BEGIN
            DELETE od
            FROM dbo.HR_WorkSummaryOtDetails od
            WHERE od.WorkDate BETWEEN @FromDate AND @ToDate
              AND (@FilterClean IS NULL OR od.UserCode LIKE '%' + @FilterClean + '%')
              AND NOT EXISTS (
                  SELECT 1 FROM dbo.HR_WorkSummary ws WITH (NOLOCK)
                  WHERE ws.UserCode = od.UserCode
                    AND ws.WorkDate = od.WorkDate
                    AND ISNULL(ws.IsManualLocked, 0) = 1
              );

            ;WITH OtWindows AS (
                SELECT
                    cr.UserCode,
                    cr.WorkDate,
                    cr.ShiftId,
                    cr.PolicyId,
                    cr.DayType,
                    cr.OtHours AS TargetOtHours,
                    cr.BreakStartTimestamp,
                    cr.BreakEndTimestamp,
                    cr.UnpaidBreakDeductionMinutes,
                    CASE WHEN cr.DayType IN ('WEEKEND', 'HOLIDAY') THEN cr.CheckInTime ELSE cr.ShiftEndTimestamp END AS OtWinStart,
                    CASE
                        WHEN cr.ApprovedOtEnd IS NOT NULL
                         AND cr.ApprovedOtEnd < cr.CheckOutTime
                         AND cr.ApprovedOtEnd > (CASE WHEN cr.DayType IN ('WEEKEND', 'HOLIDAY') THEN cr.CheckInTime ELSE cr.ShiftEndTimestamp END)
                        THEN cr.ApprovedOtEnd
                        ELSE cr.CheckOutTime
                    END AS OtWinEnd
                FROM #CalculatedResults cr
                LEFT JOIN dbo.HR_WorkSummary ws WITH (NOLOCK)
                    ON ws.UserCode = cr.UserCode AND ws.WorkDate = cr.WorkDate
                WHERE cr.OtHours > 0
                  AND ISNULL(ws.IsManualLocked, 0) = 0
                  AND cr.CheckInTime IS NOT NULL
                  AND cr.CheckOutTime IS NOT NULL
                  AND (cr.DayType IN ('WEEKEND', 'HOLIDAY') OR cr.ShiftEndTimestamp IS NOT NULL)
            ),
            RuleMatchesRaw AS (
                SELECT
                    ow.UserCode,
                    ow.WorkDate,
                    ow.ShiftId,
                    ow.DayType,
                    ow.TargetOtHours,
                    rr.RuleId,
                    rr.OtTypeCode,
                    rr.OtRatePercent,
                    rr.Priority,
                    rr.TimeFrom,
                    DATEDIFF(
                        MINUTE,
                        CASE WHEN ow.OtWinStart > rw.RuleStart THEN ow.OtWinStart ELSE rw.RuleStart END,
                        CASE WHEN ow.OtWinEnd   < rw.RuleEnd   THEN ow.OtWinEnd   ELSE rw.RuleEnd   END
                    )
                    - CASE
                        WHEN ow.DayType IN ('WEEKEND', 'HOLIDAY')
                         AND ow.UnpaidBreakDeductionMinutes > 0
                         AND ow.BreakStartTimestamp IS NOT NULL
                         AND ow.BreakEndTimestamp IS NOT NULL
                         AND rw.RuleEnd > ow.BreakStartTimestamp
                         AND rw.RuleStart < ow.BreakEndTimestamp
                        THEN
                            CASE
                                WHEN DATEDIFF(
                                    MINUTE,
                                    CASE WHEN ow.BreakStartTimestamp > rw.RuleStart THEN ow.BreakStartTimestamp ELSE rw.RuleStart END,
                                    CASE WHEN ow.BreakEndTimestamp   < rw.RuleEnd   THEN ow.BreakEndTimestamp   ELSE rw.RuleEnd   END
                                ) > ow.UnpaidBreakDeductionMinutes
                                THEN ow.UnpaidBreakDeductionMinutes
                                ELSE DATEDIFF(
                                    MINUTE,
                                    CASE WHEN ow.BreakStartTimestamp > rw.RuleStart THEN ow.BreakStartTimestamp ELSE rw.RuleStart END,
                                    CASE WHEN ow.BreakEndTimestamp   < rw.RuleEnd   THEN ow.BreakEndTimestamp   ELSE rw.RuleEnd   END
                                )
                            END
                        ELSE 0
                    END AS NetOverlapMinutes
                FROM OtWindows ow
                CROSS JOIN (SELECT 0 AS DayOffset UNION ALL SELECT 1 AS DayOffset) dOff
                INNER JOIN dbo.HR_OtRateRules rr WITH (NOLOCK)
                    ON rr.UseFlag = 1
                   AND rr.ShiftId = ow.ShiftId
                   AND rr.DayType = ow.DayType
                   AND (rr.EffectiveFrom IS NULL OR ow.WorkDate >= rr.EffectiveFrom)
                   AND (rr.EffectiveTo   IS NULL OR ow.WorkDate <= rr.EffectiveTo)
                CROSS APPLY (
                    SELECT
                        DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), rr.TimeFrom), DATEADD(DAY, dOff.DayOffset, CAST(ow.WorkDate AS DATETIME))) AS RuleStart,
                        DATEADD(SECOND, DATEDIFF(SECOND, CAST('00:00:00' AS TIME(0)), rr.TimeTo), DATEADD(DAY, dOff.DayOffset + CASE WHEN rr.IsCrossMidnight = 1 THEN 1 ELSE 0 END, CAST(ow.WorkDate AS DATETIME))) AS RuleEnd
                ) rw
                WHERE ow.OtWinEnd > rw.RuleStart
                  AND ow.OtWinStart < rw.RuleEnd
            ),
            RuleAgg AS (
                SELECT
                    rm.UserCode,
                    rm.WorkDate,
                    rm.ShiftId,
                    rm.DayType,
                    rm.TargetOtHours,
                    rm.OtTypeCode,
                    rm.OtRatePercent,
                    MIN(rm.Priority) AS MinPriority,
                    MIN(rm.TimeFrom) AS MinTimeFrom,
                    MIN(rm.RuleId) AS RuleId,
                    CAST(ROUND(SUM(rm.NetOverlapMinutes) / 60.0, 2) AS DECIMAL(5,2)) AS RawRuleHours
                FROM RuleMatchesRaw rm
                WHERE rm.NetOverlapMinutes > 0
                GROUP BY rm.UserCode, rm.WorkDate, rm.ShiftId, rm.DayType, rm.TargetOtHours, rm.OtTypeCode, rm.OtRatePercent
                HAVING SUM(rm.NetOverlapMinutes) > 0
            ),
            RuleCapped AS (
                SELECT
                    ra.*,
                    ISNULL(
                        SUM(ra.RawRuleHours) OVER (
                            PARTITION BY ra.UserCode, ra.WorkDate
                            ORDER BY ra.MinPriority ASC, ra.MinTimeFrom ASC, ra.RuleId ASC
                            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                        ),
                        0.00
                    ) AS PrevHours
                FROM RuleAgg ra
            )
            INSERT INTO dbo.HR_WorkSummaryOtDetails (UserCode, WorkDate, ShiftId, DayType, OtTypeCode, OtRatePercent, OtHours, RuleId)
            SELECT
                rc.UserCode,
                rc.WorkDate,
                rc.ShiftId,
                rc.DayType,
                rc.OtTypeCode,
                rc.OtRatePercent,
                CAST(
                    CASE
                        WHEN rc.PrevHours >= rc.TargetOtHours THEN 0.00
                        WHEN (rc.PrevHours + rc.RawRuleHours) > rc.TargetOtHours THEN (rc.TargetOtHours - rc.PrevHours)
                        ELSE rc.RawRuleHours
                    END
                    AS DECIMAL(5,2)
                ) AS OtHours,
                rc.RuleId
            FROM RuleCapped rc
            WHERE rc.PrevHours < rc.TargetOtHours;
        END

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
        RAISERROR(@ErrMsg, 16, 1);
    END CATCH
END;
GO

-- ##########################################################################################
-- PHẦN 3/5: V20261204_05__Fix_OfficeNightShift_MealBreakPaid.sql
-- ##########################################################################################
-- ==========================================================================================
-- Migration: V20261204_05__Fix_OfficeNightShift_MealBreakPaid.sql
-- Mục đích (Bước 2 - Nhóm 2 P1):
--   Đồng nhất cờ IsMealBreakPaid = 1 cho ca đêm SHIFT_OFFICE_NIGHT (20:00 - 05:36, 9.6h,
--   BreakMinutes = 0, nghỉ ăn đêm 45 phút được tính vào giờ làm việc theo Điều 109 BLLĐ),
--   tránh lệch tính nhẩm công chuẩn trên UI ShiftModal.
--   Script hoàn toàn Idempotent.
-- ==========================================================================================

SET NOCOUNT ON;

UPDATE dbo.HR_WorkShifts
SET IsMealBreakPaid = 1
WHERE ShiftCode = 'SHIFT_OFFICE_NIGHT'
  AND IsOvernight = 1
  AND ISNULL(BreakMinutes, 0) = 0
  AND ISNULL(IsMealBreakPaid, 0) = 0;
GO

-- ##########################################################################################
-- PHẦN 4/5: V20261204_06__Phase3_LeaveTypes_WorkRequests_And_Compliance.sql
-- ##########################################################################################
-- ==========================================================================================
-- Migration: V20261204_06__Phase3_LeaveTypes_WorkRequests_And_Compliance.sql
-- Mục đích (Bước 3 - Nhóm 1, 2, 3, 4):
--   1. Bổ sung 2 cột quản trị nghiệp vụ trên dbo.HR_LeaveTypes (9 -> 11 cột, <= 25 cột chuẩn):
--      - AllowSelfRequest BIT NOT NULL DEFAULT (1): Cho phép NV tự nộp đơn trên ESS hay chỉ HR lập.
--        (Tắt mặc định cho P06 - Lễ quốc gia và P12 - Nghỉ không phép).
--      - DeductsAnnualQuota BIT NOT NULL DEFAULT (0): Loại phép có trừ vào quỹ phép năm hay không.
--        (Bật mặc định cho P01 - Phép năm và AL - Phép năm cũ).
--   2. Bổ sung cột WorkingDays DECIMAL(4,1) NULL trên dbo.HR_WorkRequests (13 -> 14 cột):
--      Lưu số ngày làm việc thực tế đã trừ ngày cuối tuần theo Policy & ngày lễ HR_WorkCalendar.
--   3. Dọn sạch dữ liệu thử nghiệm bị lỗi mã hóa font (mojibake) trên HR_WorkRequests và backfill WorkingDays.
--   Script hoàn toàn Idempotent.
-- ==========================================================================================

SET NOCOUNT ON;

IF COL_LENGTH('dbo.HR_LeaveTypes', 'AllowSelfRequest') IS NULL
BEGIN
    ALTER TABLE dbo.HR_LeaveTypes
    ADD AllowSelfRequest BIT NOT NULL CONSTRAINT DF_HR_LeaveTypes_AllowSelfRequest DEFAULT (1);
END

IF COL_LENGTH('dbo.HR_LeaveTypes', 'DeductsAnnualQuota') IS NULL
BEGIN
    ALTER TABLE dbo.HR_LeaveTypes
    ADD DeductsAnnualQuota BIT NOT NULL CONSTRAINT DF_HR_LeaveTypes_DeductsAnnualQuota DEFAULT (0);
END

IF COL_LENGTH('dbo.HR_WorkRequests', 'WorkingDays') IS NULL
BEGIN
    ALTER TABLE dbo.HR_WorkRequests
    ADD WorkingDays DECIMAL(4,1) NULL;
END
GO

SET NOCOUNT ON;

-- Không cho nhân viên tự đăng ký Lễ quốc gia (P06) và Nghỉ không phép (P12) từ cổng ESS
UPDATE dbo.HR_LeaveTypes
SET AllowSelfRequest = 0
WHERE UPPER(LTRIM(RTRIM(LeaveTypeCode))) IN (N'P06', N'P12');

-- Đánh dấu loại phép trừ vào quỹ phép năm (P01 và mã cũ AL)
UPDATE dbo.HR_LeaveTypes
SET DeductsAnnualQuota = 1
WHERE UPPER(LTRIM(RTRIM(LeaveTypeCode))) IN (N'P01', N'AL');

-- Làm sạch dữ liệu đơn nghỉ bị lỗi mã hóa UTF-8 cũ (mojibake) -> chuẩn hóa về mã P01
UPDATE dbo.HR_WorkRequests
SET RequestType = N'P01'
WHERE RequestType LIKE N'Ngh%Ã%'
   OR RequestType LIKE N'%PhÃ©p%';

-- Backfill WorkingDays cho các đơn nghỉ cũ chưa có giá trị
UPDATE dbo.HR_WorkRequests
SET WorkingDays = CASE
    WHEN CAST(StartDate AS DATE) = CAST(EndDate AS DATE)
         AND UPPER(LTRIM(RTRIM(ISNULL(LeaveSession, N'FULL')))) IN (N'MORNING', N'AFTERNOON')
    THEN CAST(0.5 AS DECIMAL(4,1))
    ELSE CAST(DATEDIFF(DAY, CAST(StartDate AS DATE), CAST(EndDate AS DATE)) + 1 AS DECIMAL(4,1))
END
WHERE WorkingDays IS NULL;
GO

-- ##########################################################################################
-- PHẦN 5/5: V20261204_07__Add_ESS_TeamShiftGroups_Menu.sql
-- ##########################################################################################
-- ==========================================================================================
-- Migration: V20261204_07__Add_ESS_TeamShiftGroups_Menu.sql
-- Purpose:
--   1. Tạo nhóm quyền chuẩn DEPT_SHIFT_COORDINATOR (Người phụ trách phân ca theo nhóm bộ phận).
--   2. Bổ sung màn hình ESS mới dưới 1000_ESS:
--        - 1010_ESS_TEAM_SHIFT_GROUPS : Phân ca theo nhóm bộ phận (/ess/team-shift-groups)
--   3. Khởi tạo phân quyền trên SYS_AuthorGroupMapping (Idempotent, KHÔNG TRUNCATE):
--        - Cấp mặc định cho Admin (1), IT_MGMT (3005), HR_MGMT (3006) và DEPT_SHIFT_COORDINATOR.
--        - Để 0 cho các nhóm nhân viên thường (USERS, GA_*, ...) để HR/Admin chủ động cấp quyền.
--        - Đảm bảo menu cha 1000_ESS có IsSearch = 1 cho mọi nhóm có quyền màn hình mới.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

BEGIN TRANSACTION;

BEGIN TRY
    -- 1. Nhóm quyền người phụ trách phân ca theo nhóm cho bộ phận (tạo nếu chưa có)
    IF NOT EXISTS (SELECT 1 FROM dbo.SYS_AuthorGroups WHERE GroupName = N'DEPT_SHIFT_COORDINATOR')
    BEGIN
        INSERT INTO dbo.SYS_AuthorGroups (SecureId, GroupName, UseFlag, Comment)
        VALUES (
            NEWID(),
            N'DEPT_SHIFT_COORDINATOR',
            1,
            N'Người phụ trách quản lý và điều chỉnh phân ca theo nhóm cho bộ phận'
        );
    END;

    DECLARE @ShiftCoordGroupId INT = (
        SELECT TOP 1 GroupId
        FROM dbo.SYS_AuthorGroups
        WHERE GroupName = N'DEPT_SHIFT_COORDINATOR'
    );

    -- 2. Đăng ký / cập nhật Menu ESS 1010_ESS_TEAM_SHIFT_GROUPS dưới 1000_ESS
    IF NOT EXISTS (SELECT 1 FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1010_ESS_TEAM_SHIFT_GROUPS')
    BEGIN
        INSERT INTO dbo.SYS_ProgramMenus (
            ProgramKey, ParentProgramKey, ProgramGroup, Level, Path, ApiUrl,
            SortOrder, UseFlag, MenuFlag, Icon, ProgramName, Comment, CreatedAt, CreatedBy
        )
        VALUES (
            '1010_ESS_TEAM_SHIFT_GROUPS',
            '1000_ESS',
            'ESS',
            2,
            '/ess/team-shift-groups',
            '/api/ess/team-shift-groups',
            1010,
            1,
            1,
            'schedule',
            N'Phân ca theo nhóm bộ phận',
            N'Người phụ trách bộ phận quản lý và điều chỉnh phân ca theo nhóm thuộc bộ phận mình',
            GETDATE(),
            'MIGRATION_SYSTEM'
        );
    END
    ELSE
    BEGIN
        UPDATE dbo.SYS_ProgramMenus
        SET ParentProgramKey = '1000_ESS',
            ProgramGroup = 'ESS',
            Level = 2,
            Path = '/ess/team-shift-groups',
            ApiUrl = '/api/ess/team-shift-groups',
            SortOrder = 1010,
            UseFlag = 1,
            MenuFlag = 1,
            Icon = 'schedule',
            ProgramName = N'Phân ca theo nhóm bộ phận',
            Comment = N'Người phụ trách bộ phận quản lý và điều chỉnh phân ca theo nhóm thuộc bộ phận mình',
            UpdatedAt = GETDATE(),
            UpdatedBy = 'MIGRATION_SYSTEM'
        WHERE ProgramKey = '1010_ESS_TEAM_SHIFT_GROUPS';
    END;

    -- 3. Khởi tạo phân quyền trên SYS_AuthorGroupMapping cho tất cả nhóm đang hoạt động
    DECLARE @EssRootId INT = (SELECT TOP 1 ProgramId FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1000_ESS');
    DECLARE @OverviewId INT = (SELECT TOP 1 ProgramId FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1001_ESS_OVERVIEW');
    DECLARE @ScheduleId INT = (SELECT TOP 1 ProgramId FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1002_ESS_WORK_SCHEDULE');
    DECLARE @DailyWorkId INT = (SELECT TOP 1 ProgramId FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1003_ESS_DAILY_WORK_TIME');
    DECLARE @TeamShiftGroupId INT = (SELECT TOP 1 ProgramId FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1010_ESS_TEAM_SHIFT_GROUPS');

    IF @TeamShiftGroupId IS NOT NULL
    BEGIN
        INSERT INTO dbo.SYS_AuthorGroupMapping (GroupId, ProgramId, IsSearch, IsCreate, IsUpdate, IsDelete, IsPrint)
        SELECT
            ag.GroupId,
            @TeamShiftGroupId,
            CASE WHEN ag.GroupId IN (1, 3005, 3006) OR ag.GroupId = @ShiftCoordGroupId THEN 1 ELSE 0 END,
            CASE WHEN ag.GroupId IN (1, 3005, 3006) OR ag.GroupId = @ShiftCoordGroupId THEN 1 ELSE 0 END,
            CASE WHEN ag.GroupId IN (1, 3005, 3006) OR ag.GroupId = @ShiftCoordGroupId THEN 1 ELSE 0 END,
            CASE WHEN ag.GroupId IN (1, 3005, 3006) OR ag.GroupId = @ShiftCoordGroupId THEN 1 ELSE 0 END,
            CASE WHEN ag.GroupId IN (1, 3005, 3006) OR ag.GroupId = @ShiftCoordGroupId THEN 1 ELSE 0 END
        FROM dbo.SYS_AuthorGroups ag
        WHERE ag.UseFlag = 1
          AND NOT EXISTS (
              SELECT 1
              FROM dbo.SYS_AuthorGroupMapping existing
              WHERE existing.GroupId = ag.GroupId
                AND existing.ProgramId = @TeamShiftGroupId
          );
    END;

    -- 4. Đảm bảo nhóm DEPT_SHIFT_COORDINATOR có menu cha 1000_ESS và các màn ESS cơ bản
    IF @ShiftCoordGroupId IS NOT NULL
    BEGIN
        DECLARE @EssBasicIds TABLE (ProgramId INT);
        INSERT INTO @EssBasicIds (ProgramId)
        SELECT ProgramId
        FROM dbo.SYS_ProgramMenus
        WHERE ProgramId IN (@EssRootId, @OverviewId, @ScheduleId, @DailyWorkId)
          AND ProgramId IS NOT NULL;

        INSERT INTO dbo.SYS_AuthorGroupMapping (GroupId, ProgramId, IsSearch, IsCreate, IsUpdate, IsDelete, IsPrint)
        SELECT @ShiftCoordGroupId, b.ProgramId, 1, 0, 0, 0, 0
        FROM @EssBasicIds b
        WHERE NOT EXISTS (
            SELECT 1
            FROM dbo.SYS_AuthorGroupMapping m
            WHERE m.GroupId = @ShiftCoordGroupId
              AND m.ProgramId = b.ProgramId
        );
    END;

    -- 5. Cascade IsSearch = 1 cho menu cha 1000_ESS với mọi nhóm được cấp 1010_ESS_TEAM_SHIFT_GROUPS
    IF @EssRootId IS NOT NULL AND @TeamShiftGroupId IS NOT NULL
    BEGIN
        INSERT INTO dbo.SYS_AuthorGroupMapping (GroupId, ProgramId, IsSearch, IsCreate, IsUpdate, IsDelete, IsPrint)
        SELECT DISTINCT m.GroupId, @EssRootId, 1, 0, 0, 0, 0
        FROM dbo.SYS_AuthorGroupMapping m
        WHERE m.ProgramId = @TeamShiftGroupId
          AND m.IsSearch = 1
          AND NOT EXISTS (
              SELECT 1
              FROM dbo.SYS_AuthorGroupMapping p
              WHERE p.GroupId = m.GroupId
                AND p.ProgramId = @EssRootId
          );

        UPDATE p
        SET p.IsSearch = 1
        FROM dbo.SYS_AuthorGroupMapping p
        WHERE p.ProgramId = @EssRootId
          AND EXISTS (
              SELECT 1
              FROM dbo.SYS_AuthorGroupMapping c
              WHERE c.GroupId = p.GroupId
                AND c.ProgramId = @TeamShiftGroupId
                AND c.IsSearch = 1
          );
    END;

    COMMIT TRANSACTION;
    PRINT N'[MIGRATION] V20261204_07__Add_ESS_TeamShiftGroups_Menu thành công.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    DECLARE @ErrSev INT = ERROR_SEVERITY();
    DECLARE @ErrState INT = ERROR_STATE();
    RAISERROR(@ErrMsg, @ErrSev, @ErrState);
END CATCH;
GO

-- ##########################################################################################
-- PHẦN CUỐI: ĐỒNG BỘ LỊCH SỬ MIGRATION (dbo.__DbMigrationHistory) & KIỂM TRA SAU TRIỂN KHAI
-- ##########################################################################################
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_SCHEMA = 'dbo' AND TABLE_NAME = '__DbMigrationHistory')
BEGIN
    CREATE TABLE [dbo].[__DbMigrationHistory] (
        [MigrationId] NVARCHAR(255) NOT NULL PRIMARY KEY,
        [Description] NVARCHAR(500) NULL,
        [AppliedAt] DATETIME NOT NULL DEFAULT GETDATE(),
        [ExecutionTimeMs] BIGINT NOT NULL,
        [AppliedBy] NVARCHAR(100) NOT NULL DEFAULT 'DBA_RELEASE_SCRIPT',
        [Status] NVARCHAR(50) NOT NULL DEFAULT 'SUCCESS',
        [ErrorMessage] NVARCHAR(MAX) NULL
    );
END;

DECLARE @AppliedMigrations TABLE (MigrationId NVARCHAR(255), Description NVARCHAR(500));
INSERT INTO @AppliedMigrations (MigrationId, Description) VALUES
    (N'V20261204_03__Add_SeasonalEffectEnabled_To_SYS_UserThemeSettings.sql', N'Áp dụng qua script tổng hợp REAL 04/12/2026'),
    (N'V20261204_04__Phase2_P0_ShiftSchedules_And_TimesheetEngine.sql',       N'Áp dụng qua script tổng hợp REAL 04/12/2026'),
    (N'V20261204_05__Fix_OfficeNightShift_MealBreakPaid.sql',                 N'Áp dụng qua script tổng hợp REAL 04/12/2026'),
    (N'V20261204_06__Phase3_LeaveTypes_WorkRequests_And_Compliance.sql',      N'Áp dụng qua script tổng hợp REAL 04/12/2026'),
    (N'V20261204_07__Add_ESS_TeamShiftGroups_Menu.sql',                       N'Áp dụng qua script tổng hợp REAL 04/12/2026');

INSERT INTO dbo.__DbMigrationHistory (MigrationId, Description, AppliedAt, ExecutionTimeMs, AppliedBy, Status)
SELECT m.MigrationId, m.Description, GETDATE(), 0, N'DBA_RELEASE_SCRIPT', N'SUCCESS'
FROM @AppliedMigrations m
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.__DbMigrationHistory h WHERE h.MigrationId = m.MigrationId
);
GO

-- Kiểm tra nhanh sau khi chạy
SELECT
    CASE WHEN COL_LENGTH('dbo.SYS_UserThemeSettings', 'SeasonalEffectEnabled') IS NOT NULL THEN N'OK' ELSE N'MISSING' END AS Col_SeasonalEffectEnabled,
    CASE WHEN OBJECT_ID('dbo.HR_ShiftGroupSchedules', 'U') IS NOT NULL THEN N'OK' ELSE N'MISSING' END AS Table_HR_ShiftGroupSchedules,
    (SELECT COUNT(1) FROM dbo.HR_ShiftGroupSchedules WHERE UseFlag = 1) AS ActiveShiftSchedules,
    CASE WHEN COL_LENGTH('dbo.HR_LeaveTypes', 'AllowSelfRequest') IS NOT NULL THEN N'OK' ELSE N'MISSING' END AS Col_AllowSelfRequest,
    CASE WHEN COL_LENGTH('dbo.HR_LeaveTypes', 'DeductsAnnualQuota') IS NOT NULL THEN N'OK' ELSE N'MISSING' END AS Col_DeductsAnnualQuota,
    CASE WHEN COL_LENGTH('dbo.HR_WorkRequests', 'WorkingDays') IS NOT NULL THEN N'OK' ELSE N'MISSING' END AS Col_WorkingDays,
    CASE WHEN EXISTS (SELECT 1 FROM dbo.SYS_ProgramMenus WHERE ProgramKey = '1010_ESS_TEAM_SHIFT_GROUPS') THEN N'OK' ELSE N'MISSING' END AS Menu_1010_ESS_TEAM_SHIFT_GROUPS,
    CASE WHEN EXISTS (SELECT 1 FROM dbo.SYS_AuthorGroups WHERE GroupName = N'DEPT_SHIFT_COORDINATOR') THEN N'OK' ELSE N'MISSING' END AS Role_DEPT_SHIFT_COORDINATOR;
GO
