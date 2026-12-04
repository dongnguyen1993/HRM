-- ==========================================================================================
-- Script: seed_shift_groups_from_it_template.sql
-- Mục đích:
--   Tạo dữ liệu mẫu cho màn hình "Phân ca theo Nhóm" (HR_ShiftGroups, HR_ShiftGroupMembers,
--   HR_ShiftGroupHistories) dựa theo đúng chuẩn mẫu IT đang có (VP_IT_DAY / VP_IT_NIGHT):
--     - Giữ nguyên 100% các nhóm & thành viên hiện có (VP_IT_DAY, VP_IT_NIGHT...)
--     - Khối Văn phòng (DepartmentType = N'Văn phòng'):
--         + Prefix VP_ -> VP_{DEPT}_DAY (Shift OFFICE_DAY) & VP_{DEPT}_NIGHT (Shift OFFICE_NIGHT)
--     - Khối Sản xuất (DepartmentType = N'Sản xuất'):
--         + Prefix SX_ -> SX_{DEPT}_DAY (Shift PROD_DAY) & SX_{DEPT}_NIGHT (Shift PROD_NIGHT)
--     - Phân bổ nhân sự vào Ca Ngày / Ca Đêm theo dữ liệu ca thực tế gần nhất trong HR_WorkSummary
--       (chỉ tạo nhóm CA ĐÊM cho những phòng ban thực sự có nhân sự đi ca đêm để tránh nhóm rỗng).
--     - Ghi đầy đủ lịch sử CREATE_GROUP & ADD_MEMBERS vào HR_ShiftGroupHistories.
--   Idempotent: Chạy lại nhiều lần an toàn, không tạo trùng nhóm hoặc trùng thành viên.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @EffectiveDate DATE = CAST(GETDATE() AS DATE);
    DECLARE @OperatorCode NVARCHAR(50) = N'SYSTEM_SEED';
    DECLARE @OperatorName NVARCHAR(150) = N'Hệ thống (Khởi tạo theo mẫu IT)';

    -- 1. Nạp ShiftId & thông tin ca làm việc từ HR_WorkShifts
    DECLARE @OfficeDayShiftId INT,   @OfficeDayShiftName NVARCHAR(150),   @OfficeDayTime NVARCHAR(20);
    DECLARE @OfficeNightShiftId INT, @OfficeNightShiftName NVARCHAR(150), @OfficeNightTime NVARCHAR(20);
    DECLARE @ProdDayShiftId INT,     @ProdDayShiftName NVARCHAR(150),     @ProdDayTime NVARCHAR(20);
    DECLARE @ProdNightShiftId INT,   @ProdNightShiftName NVARCHAR(150),   @ProdNightTime NVARCHAR(20);

    SELECT TOP 1
        @OfficeDayShiftId = ShiftId,
        @OfficeDayShiftName = ShiftName,
        @OfficeDayTime = CONVERT(VARCHAR(5), StartTime, 108) + N' - ' + CONVERT(VARCHAR(5), EndTime, 108)
    FROM dbo.HR_WorkShifts WITH (NOLOCK)
    WHERE ShiftCode = 'SHIFT_OFFICE_DAY' AND UseFlag = 1;

    SELECT TOP 1
        @OfficeNightShiftId = ShiftId,
        @OfficeNightShiftName = ShiftName,
        @OfficeNightTime = CONVERT(VARCHAR(5), StartTime, 108) + N' - ' + CONVERT(VARCHAR(5), EndTime, 108)
    FROM dbo.HR_WorkShifts WITH (NOLOCK)
    WHERE ShiftCode = 'SHIFT_OFFICE_NIGHT' AND UseFlag = 1;

    SELECT TOP 1
        @ProdDayShiftId = ShiftId,
        @ProdDayShiftName = ShiftName,
        @ProdDayTime = CONVERT(VARCHAR(5), StartTime, 108) + N' - ' + CONVERT(VARCHAR(5), EndTime, 108)
    FROM dbo.HR_WorkShifts WITH (NOLOCK)
    WHERE ShiftCode = 'SHIFT_PROD_DAY' AND UseFlag = 1;

    SELECT TOP 1
        @ProdNightShiftId = ShiftId,
        @ProdNightShiftName = ShiftName,
        @ProdNightTime = CONVERT(VARCHAR(5), StartTime, 108) + N' - ' + CONVERT(VARCHAR(5), EndTime, 108)
    FROM dbo.HR_WorkShifts WITH (NOLOCK)
    WHERE ShiftCode = 'SHIFT_PROD_NIGHT' AND UseFlag = 1;

    IF @OfficeDayShiftId IS NULL OR @OfficeNightShiftId IS NULL OR @ProdDayShiftId IS NULL OR @ProdNightShiftId IS NULL
    BEGIN
        RAISERROR(N'Thiếu cấu hình ca chuẩn (SHIFT_OFFICE_DAY/NIGHT, SHIFT_PROD_DAY/NIGHT) trong dbo.HR_WorkShifts!', 16, 1);
    END;

    -- 2. Xác định phân nhóm dự kiến cho toàn bộ nhân sự active chưa thuộc nhóm ca nào
    IF OBJECT_ID('tempdb..#EmpShiftPlan') IS NOT NULL DROP TABLE #EmpShiftPlan;

    ;WITH LastShift AS (
        SELECT
            LTRIM(RTRIM(ws.UserCode)) AS UserCode,
            ws.ShiftId,
            ROW_NUMBER() OVER (PARTITION BY LTRIM(RTRIM(ws.UserCode)) ORDER BY ws.WorkDate DESC, ws.LogId DESC) AS rn
        FROM dbo.HR_WorkSummary ws WITH (NOLOCK)
        WHERE ws.CheckInTime IS NOT NULL
    ),
    UnassignedEmps AS (
        SELECT
            LTRIM(RTRIM(e.UserCode)) AS UserCode,
            d.DepartmentId,
            UPPER(LTRIM(RTRIM(d.DepartmentCode))) AS DeptCode,
            LTRIM(RTRIM(d.DepartmentName)) AS DeptName,
            UPPER(LTRIM(RTRIM(ISNULL(p.DepartmentCode, N'')))) AS ParentCode,
            CASE
                WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'VAN PHONG', N'OFFICE')
                THEN N'VP'
                ELSE N'SX'
            END AS BlockPrefix,
            CASE
                WHEN ls.ShiftId IN (@OfficeNightShiftId, @ProdNightShiftId) THEN N'NIGHT'
                ELSE N'DAY'
            END AS ShiftSlot
        FROM dbo.HR_Employees e WITH (NOLOCK)
        INNER JOIN dbo.HR_Departments d WITH (NOLOCK)
            ON e.DepartmentId = d.DepartmentId
        LEFT JOIN dbo.HR_Departments p WITH (NOLOCK)
            ON d.ParentDepartmentId = p.DepartmentId
        LEFT JOIN LastShift ls
            ON ls.UserCode = LTRIM(RTRIM(e.UserCode)) AND ls.rn = 1
        WHERE ISNULL(e.UseFlag, 1) = 1
          AND ISNULL(e.Status, 1) = 1
          AND NULLIF(LTRIM(RTRIM(ISNULL(e.UserCode, N''))), N'') IS NOT NULL
          AND NOT EXISTS (
              SELECT 1
              FROM dbo.HR_ShiftGroupMembers m WITH (NOLOCK)
              WHERE LTRIM(RTRIM(m.UserCode)) = LTRIM(RTRIM(e.UserCode))
                AND m.UseFlag = 1
          )
    )
    SELECT
        ue.UserCode,
        ue.DepartmentId,
        ue.BlockPrefix + N'_' + ue.DeptCode + N'_' + ue.ShiftSlot AS GroupCode,
        CASE
            WHEN ue.ParentCode <> N'' AND UPPER(ue.DeptName) NOT LIKE ue.ParentCode + N'%'
            THEN ue.ParentCode + N' - ' + UPPER(ue.DeptName)
            ELSE UPPER(ue.DeptName)
        END + CASE WHEN ue.ShiftSlot = N'NIGHT' THEN N' CA ĐÊM' ELSE N' CA NGÀY' END AS GroupName,
        CASE
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'DAY'   THEN @OfficeDayShiftId
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'NIGHT' THEN @OfficeNightShiftId
            WHEN ue.BlockPrefix = N'SX' AND ue.ShiftSlot = N'DAY'   THEN @ProdDayShiftId
            ELSE @ProdNightShiftId
        END AS ShiftId,
        CASE
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'DAY'   THEN @OfficeDayShiftName
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'NIGHT' THEN @OfficeNightShiftName
            WHEN ue.BlockPrefix = N'SX' AND ue.ShiftSlot = N'DAY'   THEN @ProdDayShiftName
            ELSE @ProdNightShiftName
        END AS ShiftName,
        CASE
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'DAY'   THEN @OfficeDayTime
            WHEN ue.BlockPrefix = N'VP' AND ue.ShiftSlot = N'NIGHT' THEN @OfficeNightTime
            WHEN ue.BlockPrefix = N'SX' AND ue.ShiftSlot = N'DAY'   THEN @ProdDayTime
            ELSE @ProdNightTime
        END AS ShiftTimeRange
    INTO #EmpShiftPlan
    FROM UnassignedEmps ue;

    -- 3. Tạo các nhóm ca mới chưa tồn tại trong dbo.HR_ShiftGroups
    DECLARE @CreatedGroups TABLE (
        GroupId INT NOT NULL,
        GroupCode NVARCHAR(50) NOT NULL,
        GroupName NVARCHAR(150) NOT NULL,
        ShiftId INT NOT NULL
    );

    ;WITH DistinctGroups AS (
        SELECT DISTINCT
            DepartmentId,
            GroupCode,
            GroupName,
            ShiftId
        FROM #EmpShiftPlan
    )
    INSERT INTO dbo.HR_ShiftGroups (
        GroupCode, GroupName, DepartmentId, ShiftId, EffectiveFrom, EffectiveTo, Description, UseFlag, CreatedAt, CreatedBy
    )
    OUTPUT inserted.GroupId, inserted.GroupCode, inserted.GroupName, inserted.ShiftId
    INTO @CreatedGroups (GroupId, GroupCode, GroupName, ShiftId)
    SELECT
        dg.GroupCode,
        dg.GroupName,
        dg.DepartmentId,
        dg.ShiftId,
        @EffectiveDate,
        NULL,
        dg.GroupName,
        1,
        GETDATE(),
        @OperatorCode
    FROM DistinctGroups dg
    WHERE NOT EXISTS (
        SELECT 1
        FROM dbo.HR_ShiftGroups g WITH (NOLOCK)
        WHERE UPPER(LTRIM(RTRIM(g.GroupCode))) = UPPER(LTRIM(RTRIM(dg.GroupCode)))
    )
    ORDER BY dg.GroupCode ASC;

    -- 4. Ghi lịch sử CREATE_GROUP cho các nhóm mới tạo
    INSERT INTO dbo.HR_ShiftGroupHistories (
        GroupId, GroupCode, GroupName, ActionType,
        TargetGroupId, TargetGroupName,
        OldShiftId, OldShiftName, NewShiftId, NewShiftName,
        EffectiveDate, AffectedUserCodes, AffectedCount,
        Summary, Note, ChangedBy, ChangedByName, ChangedAt
    )
    SELECT
        cg.GroupId,
        cg.GroupCode,
        cg.GroupName,
        'CREATE_GROUP',
        NULL,
        NULL,
        NULL,
        NULL,
        cg.ShiftId,
        ws.ShiftName,
        @EffectiveDate,
        NULL,
        0,
        N'Tạo nhóm mới [' + cg.GroupCode + N'] áp dụng ca ' + ws.ShiftName + N' (' + CONVERT(VARCHAR(5), ws.StartTime, 108) + N' - ' + CONVERT(VARCHAR(5), ws.EndTime, 108) + N') (hiệu lực từ ' + CONVERT(VARCHAR(10), @EffectiveDate, 103) + N')',
        N'Khởi tạo dữ liệu mẫu theo chuẩn nhóm IT',
        @OperatorCode,
        @OperatorName,
        GETDATE()
    FROM @CreatedGroups cg
    INNER JOIN dbo.HR_WorkShifts ws WITH (NOLOCK) ON ws.ShiftId = cg.ShiftId;

    -- 5. Gán toàn bộ nhân sự chưa có nhóm vào đúng nhóm ca tương ứng
    DECLARE @InsertedMembers TABLE (
        GroupId INT NOT NULL,
        UserCode NVARCHAR(50) NOT NULL
    );

    INSERT INTO dbo.HR_ShiftGroupMembers (
        GroupId, UserCode, AssignedDate, Note, UseFlag, CreatedAt, CreatedBy
    )
    OUTPUT inserted.GroupId, inserted.UserCode
    INTO @InsertedMembers (GroupId, UserCode)
    SELECT
        g.GroupId,
        p.UserCode,
        @EffectiveDate,
        N'Thêm nhân viên khi tạo nhóm',
        1,
        GETDATE(),
        @OperatorCode
    FROM #EmpShiftPlan p
    INNER JOIN dbo.HR_ShiftGroups g WITH (NOLOCK)
        ON UPPER(LTRIM(RTRIM(g.GroupCode))) = UPPER(LTRIM(RTRIM(p.GroupCode)))
    WHERE NOT EXISTS (
        SELECT 1
        FROM dbo.HR_ShiftGroupMembers m WITH (NOLOCK)
        WHERE LTRIM(RTRIM(m.UserCode)) = p.UserCode
          AND m.UseFlag = 1
    );

    -- 6. Ghi lịch sử ADD_MEMBERS theo từng nhóm vừa được thêm thành viên
    ;WITH AddedByGroup AS (
        SELECT
            im.GroupId,
            COUNT(1) AS AddedCount,
            STRING_AGG(CAST(im.UserCode AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY im.UserCode) AS UserCodesCsv
        FROM @InsertedMembers im
        GROUP BY im.GroupId
    )
    INSERT INTO dbo.HR_ShiftGroupHistories (
        GroupId, GroupCode, GroupName, ActionType,
        TargetGroupId, TargetGroupName,
        OldShiftId, OldShiftName, NewShiftId, NewShiftName,
        EffectiveDate, AffectedUserCodes, AffectedCount,
        Summary, Note, ChangedBy, ChangedByName, ChangedAt
    )
    SELECT
        g.GroupId,
        g.GroupCode,
        g.GroupName,
        'ADD_MEMBERS',
        NULL,
        NULL,
        NULL,
        NULL,
        g.ShiftId,
        ws.ShiftName,
        @EffectiveDate,
        abg.UserCodesCsv,
        abg.AddedCount,
        N'Thêm ' + CAST(abg.AddedCount AS NVARCHAR(10)) + N' nhân viên vào nhóm [' + g.GroupName + N'] (Ca: ' + ws.ShiftName + N')',
        N'Khởi tạo dữ liệu mẫu theo chuẩn nhóm IT',
        @OperatorCode,
        @OperatorName,
        GETDATE()
    FROM AddedByGroup abg
    INNER JOIN dbo.HR_ShiftGroups g WITH (NOLOCK) ON g.GroupId = abg.GroupId
    INNER JOIN dbo.HR_WorkShifts ws WITH (NOLOCK) ON ws.ShiftId = g.ShiftId;

    DECLARE @NewGroupsCnt INT = (SELECT COUNT(1) FROM @CreatedGroups);
    DECLARE @NewMembersCnt INT = (SELECT COUNT(1) FROM @InsertedMembers);

    COMMIT TRANSACTION;

    SELECT
        @NewGroupsCnt AS NewlyCreatedGroups,
        @NewMembersCnt AS NewlyAssignedMembers,
        (SELECT COUNT(1) FROM dbo.HR_ShiftGroups WHERE UseFlag = 1) AS TotalActiveGroups,
        (SELECT COUNT(1) FROM dbo.HR_ShiftGroupMembers WHERE UseFlag = 1) AS TotalActiveMembers;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    RAISERROR(@ErrMsg, 16, 1);
END CATCH;
GO
