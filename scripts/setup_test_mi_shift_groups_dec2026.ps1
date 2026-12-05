# ==============================================================================
# Giai đoạn 1: Khởi tạo 4 nhóm ca chuẩn & nhân viên mẫu cho bộ phận MI (Tháng 12/2026)
# Chỉ chạy trên HRM_TEST_DB (tiền tố TEST_MI_..., tuyệt đối không chạm DB thật)
# ==============================================================================
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$cfgPath = 'd:\HRM\HRM.Backend\HRM.Backend\appsettings.Development.json'
$cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
$cs = $cfg.ConnectionStrings.DefaultConnection

if ([string]::IsNullOrWhiteSpace($cs) -or ($cs -notmatch 'HRM_TEST_DB')) {
    throw "SAFETY GUARD ABORTED: Connection string does NOT target HRM_TEST_DB!"
}

$sql = @"
SET NOCOUNT ON;
BEGIN TRY
    BEGIN TRANSACTION;

    -- 1. Xác định DepartmentId bộ phận MI (SMPS_MI) và 4 ShiftId chuẩn
    DECLARE @MiDeptId INT = (SELECT TOP 1 DepartmentId FROM dbo.HR_Departments WHERE DepartmentCode = N'SMPS_MI' AND ISNULL(UseFlag,1) = 1);
    IF @MiDeptId IS NULL
        SET @MiDeptId = (SELECT TOP 1 DepartmentId FROM dbo.HR_Departments WHERE DepartmentName = N'MI' AND ISNULL(UseFlag,1) = 1);
    IF @MiDeptId IS NULL THROW 50001, N'Không tìm thấy phòng ban MI (SMPS_MI) trong HR_Departments!', 1;

    DECLARE @ShiftOfficeDay   INT = (SELECT TOP 1 ShiftId FROM dbo.HR_WorkShifts WHERE ShiftCode = N'SHIFT_OFFICE_DAY' AND UseFlag = 1);
    DECLARE @ShiftOfficeNight INT = (SELECT TOP 1 ShiftId FROM dbo.HR_WorkShifts WHERE ShiftCode = N'SHIFT_OFFICE_NIGHT' AND UseFlag = 1);
    DECLARE @ShiftProdDay     INT = (SELECT TOP 1 ShiftId FROM dbo.HR_WorkShifts WHERE ShiftCode = N'SHIFT_PROD_DAY' AND UseFlag = 1);
    DECLARE @ShiftProdNight   INT = (SELECT TOP 1 ShiftId FROM dbo.HR_WorkShifts WHERE ShiftCode = N'SHIFT_PROD_NIGHT' AND UseFlag = 1);
    DECLARE @EmpAuthGroupId   INT = ISNULL((SELECT TOP 1 GroupId FROM dbo.SYS_AuthorGroups WHERE GroupName = N'USERS' AND UseFlag = 1), 2002);

    -- 2. Dọn dữ liệu Phase 1 cũ (chỉ tiền tố TEST_MI_ của Phase 1, không đụng TEST_MI_T12_ hoặc dữ liệu thật)
    DELETE FROM dbo.HR_ShiftGroupHistories
    WHERE GroupCode IN (N'TEST_MI_OFFICE_DAY', N'TEST_MI_OFFICE_NIGHT', N'TEST_MI_PROD_DAY', N'TEST_MI_PROD_NIGHT')
       OR AffectedUserCodes LIKE N'%TEST_MI_OD%'
       OR AffectedUserCodes LIKE N'%TEST_MI_ON%'
       OR AffectedUserCodes LIKE N'%TEST_MI_PD%'
       OR AffectedUserCodes LIKE N'%TEST_MI_PN%'
       OR AffectedUserCodes LIKE N'%TEST_MI_ROT%';

    DELETE FROM dbo.HR_ShiftGroupMembers
    WHERE UserCode IN (N'TEST_MI_OD01', N'TEST_MI_OD02', N'TEST_MI_ON01', N'TEST_MI_ON02',
                       N'TEST_MI_PD01', N'TEST_MI_PD02', N'TEST_MI_PN01', N'TEST_MI_PN02',
                       N'TEST_MI_ROT01', N'TEST_MI_ROT02')
       OR GroupId IN (SELECT GroupId FROM dbo.HR_ShiftGroups WHERE GroupCode IN (N'TEST_MI_OFFICE_DAY', N'TEST_MI_OFFICE_NIGHT', N'TEST_MI_PROD_DAY', N'TEST_MI_PROD_NIGHT'));

    DELETE FROM dbo.HR_ShiftGroupSchedules
    WHERE GroupId IN (SELECT GroupId FROM dbo.HR_ShiftGroups WHERE GroupCode IN (N'TEST_MI_OFFICE_DAY', N'TEST_MI_OFFICE_NIGHT', N'TEST_MI_PROD_DAY', N'TEST_MI_PROD_NIGHT'));

    DELETE FROM dbo.HR_ShiftGroups
    WHERE GroupCode IN (N'TEST_MI_OFFICE_DAY', N'TEST_MI_OFFICE_NIGHT', N'TEST_MI_PROD_DAY', N'TEST_MI_PROD_NIGHT');

    DELETE FROM dbo.HR_Employees
    WHERE UserCode IN (N'TEST_MI_OD01', N'TEST_MI_OD02', N'TEST_MI_ON01', N'TEST_MI_ON02',
                       N'TEST_MI_PD01', N'TEST_MI_PD02', N'TEST_MI_PN01', N'TEST_MI_PN02',
                       N'TEST_MI_ROT01', N'TEST_MI_ROT02');

    DELETE FROM dbo.SYS_UserGroupMapping
    WHERE UserId IN (SELECT UserId FROM dbo.SYS_Users WHERE UserCode IN (
        N'TEST_MI_OD01', N'TEST_MI_OD02', N'TEST_MI_ON01', N'TEST_MI_ON02',
        N'TEST_MI_PD01', N'TEST_MI_PD02', N'TEST_MI_PN01', N'TEST_MI_PN02',
        N'TEST_MI_ROT01', N'TEST_MI_ROT02'));

    DELETE FROM dbo.SYS_Users
    WHERE UserCode IN (N'TEST_MI_OD01', N'TEST_MI_OD02', N'TEST_MI_ON01', N'TEST_MI_ON02',
                       N'TEST_MI_PD01', N'TEST_MI_PD02', N'TEST_MI_PN01', N'TEST_MI_PN02',
                       N'TEST_MI_ROT01', N'TEST_MI_ROT02');

    -- 3. Tạo đủ 4 nhóm ca chuẩn cho phòng MI trong màn hình Phân ca theo Nhóm
    DECLARE @GrpOD INT, @GrpON INT, @GrpPD INT, @GrpPN INT;

    INSERT INTO dbo.HR_ShiftGroups (GroupCode, GroupName, DepartmentId, ShiftId, EffectiveFrom, EffectiveTo, Description, UseFlag, CreatedAt, CreatedBy)
    VALUES (N'TEST_MI_OFFICE_DAY', N'MI_OFFICE_DAY (Văn phòng - Ca Ngày 9.6h)', @MiDeptId, @ShiftOfficeDay, '2026-12-01', NULL,
            N'Nhóm Văn phòng bộ phận MI - Ca Ngày SHIFT_OFFICE_DAY (T2-T6, 07:30-18:00, ăn trưa 54p)', 1, GETDATE(), N'ADMIN');
    SET @GrpOD = SCOPE_IDENTITY();

    INSERT INTO dbo.HR_ShiftGroups (GroupCode, GroupName, DepartmentId, ShiftId, EffectiveFrom, EffectiveTo, Description, UseFlag, CreatedAt, CreatedBy)
    VALUES (N'TEST_MI_OFFICE_NIGHT', N'MI_OFFICE_NIGHT (Văn phòng - Ca Đêm 9.6h)', @MiDeptId, @ShiftOfficeNight, '2026-12-01', NULL,
            N'Nhóm Văn phòng bộ phận MI - Ca Đêm SHIFT_OFFICE_NIGHT (T2-T6, 20:00-05:36)', 1, GETDATE(), N'ADMIN');
    SET @GrpON = SCOPE_IDENTITY();

    INSERT INTO dbo.HR_ShiftGroups (GroupCode, GroupName, DepartmentId, ShiftId, EffectiveFrom, EffectiveTo, Description, UseFlag, CreatedAt, CreatedBy)
    VALUES (N'TEST_MI_PROD_DAY', N'MI_PROD_DAY (Sản xuất - Ca Ngày 8.0h)', @MiDeptId, @ShiftProdDay, '2026-12-01', NULL,
            N'Nhóm Sản xuất bộ phận MI - Ca Ngày SHIFT_PROD_DAY (T2-T7, 07:30-16:30, ăn trưa 60p)', 1, GETDATE(), N'ADMIN');
    SET @GrpPD = SCOPE_IDENTITY();

    INSERT INTO dbo.HR_ShiftGroups (GroupCode, GroupName, DepartmentId, ShiftId, EffectiveFrom, EffectiveTo, Description, UseFlag, CreatedAt, CreatedBy)
    VALUES (N'TEST_MI_PROD_NIGHT', N'MI_PROD_NIGHT (Sản xuất - Ca Đêm 8.0h)', @MiDeptId, @ShiftProdNight, '2026-12-01', NULL,
            N'Nhóm Sản xuất bộ phận MI - Ca Đêm SHIFT_PROD_NIGHT (T2-T7, 20:00-04:00)', 1, GETDATE(), N'ADMIN');
    SET @GrpPN = SCOPE_IDENTITY();

    -- Lịch trình áp dụng ca cho 4 nhóm từ 01/12/2026
    INSERT INTO dbo.HR_ShiftGroupSchedules (GroupId, ShiftId, EffectiveFrom, EffectiveTo, Note, UseFlag, CreatedAt, CreatedBy)
    VALUES
        (@GrpOD, @ShiftOfficeDay,   '2026-12-01', NULL, N'Khởi tạo MI_OFFICE_DAY tháng 12/2026', 1, GETDATE(), N'ADMIN'),
        (@GrpON, @ShiftOfficeNight, '2026-12-01', NULL, N'Khởi tạo MI_OFFICE_NIGHT tháng 12/2026', 1, GETDATE(), N'ADMIN'),
        (@GrpPD, @ShiftProdDay,     '2026-12-01', NULL, N'Khởi tạo MI_PROD_DAY tháng 12/2026', 1, GETDATE(), N'ADMIN'),
        (@GrpPN, @ShiftProdNight,   '2026-12-01', NULL, N'Khởi tạo MI_PROD_NIGHT tháng 12/2026', 1, GETDATE(), N'ADMIN');

    -- Lịch sử tạo 4 nhóm ca
    INSERT INTO dbo.HR_ShiftGroupHistories
        (GroupId, GroupCode, GroupName, ActionType, NewShiftId, NewShiftName, EffectiveDate, AffectedCount, Summary, Note, ChangedBy, ChangedByName, ChangedAt)
    VALUES
        (@GrpOD, N'TEST_MI_OFFICE_DAY',   N'MI_OFFICE_DAY (Văn phòng - Ca Ngày 9.6h)',  'CREATE_GROUP', @ShiftOfficeDay,   N'SHIFT_OFFICE_DAY (07:30 - 18:00)',   '2026-12-01', 0, N'Khởi tạo nhóm MI_OFFICE_DAY (Policy OFFICE)', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpON, N'TEST_MI_OFFICE_NIGHT', N'MI_OFFICE_NIGHT (Văn phòng - Ca Đêm 9.6h)', 'CREATE_GROUP', @ShiftOfficeNight, N'SHIFT_OFFICE_NIGHT (20:00 - 05:36)', '2026-12-01', 0, N'Khởi tạo nhóm MI_OFFICE_NIGHT (Policy OFFICE)', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPD, N'TEST_MI_PROD_DAY',     N'MI_PROD_DAY (Sản xuất - Ca Ngày 8.0h)',     'CREATE_GROUP', @ShiftProdDay,     N'SHIFT_PROD_DAY (07:30 - 16:30)',     '2026-12-01', 0, N'Khởi tạo nhóm MI_PROD_DAY (Policy PRODUCTION)', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPN, N'TEST_MI_PROD_NIGHT',   N'MI_PROD_NIGHT (Sản xuất - Ca Đêm 8.0h)',    'CREATE_GROUP', @ShiftProdNight,   N'SHIFT_PROD_NIGHT (20:00 - 04:00)',   '2026-12-01', 0, N'Khởi tạo nhóm MI_PROD_NIGHT (Policy PRODUCTION)', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE());

    -- 4. Khởi tạo 10 nhân viên mẫu thuộc bộ phận MI (cả Văn phòng OFFICE và Sản xuất PRODUCTION)
    DECLARE @EmpSpecs TABLE (
        UserCode NVARCHAR(50), FullName NVARCHAR(150), DeptType NVARCHAR(30), DirectIndirect NVARCHAR(30), JoinDate DATE
    );
    INSERT INTO @EmpSpecs VALUES
        (N'TEST_MI_OD01',  N'TEST MI Văn Phòng Ca Ngày 01',   N'OFFICE',     N'INDIRECT', '2020-01-01'),
        (N'TEST_MI_OD02',  N'TEST MI Văn Phòng Ca Ngày 02',   N'OFFICE',     N'INDIRECT', '2024-01-01'),
        (N'TEST_MI_ON01',  N'TEST MI Văn Phòng Ca Đêm 01',    N'OFFICE',     N'INDIRECT', '2024-01-01'),
        (N'TEST_MI_ON02',  N'TEST MI Văn Phòng Ca Đêm 02',    N'OFFICE',     N'INDIRECT', '2024-01-01'),
        (N'TEST_MI_PD01',  N'TEST MI Sản Xuất Ca Ngày 01',    N'PRODUCTION', N'DIRECT',   '2024-01-01'),
        (N'TEST_MI_PD02',  N'TEST MI Sản Xuất Ca Ngày 02',    N'PRODUCTION', N'DIRECT',   '2024-01-01'),
        (N'TEST_MI_PN01',  N'TEST MI Sản Xuất Ca Đêm 01',     N'PRODUCTION', N'DIRECT',   '2024-01-01'),
        (N'TEST_MI_PN02',  N'TEST MI Sản Xuất Ca Đêm 02',     N'PRODUCTION', N'DIRECT',   '2024-01-01'),
        (N'TEST_MI_ROT01', N'TEST MI Đảo Ca Ngày->Đêm 15/12', N'PRODUCTION', N'DIRECT',   '2024-01-01'),
        (N'TEST_MI_ROT02', N'TEST MI Đảo Ca Đêm->Ngày 15/12', N'PRODUCTION', N'DIRECT',   '2024-01-01');

    -- Dummy BCrypt hash (dữ liệu mẫu hiển thị trên DB Test)
    DECLARE @PwdHash NVARCHAR(200) = N'$2a$11$N9qo8uLOickgx2ZMRZoMyeIjZAgcfl7p92ldGxad68LJZdL17lhWy';

    INSERT INTO dbo.SYS_Users
        (SecureId, UserCode, PasswordHash, FullName, Email, Plant, Status, UseFlag,
         MustChangePassword, FailedLoginCount, TokenVersion, DepartmentId, DepartmentCode,
         PasswordChangedAt, CreatedAt, UpdatedAt)
    SELECT
        NEWID(), s.UserCode, @PwdHash, s.FullName, LOWER(s.UserCode) + N'@hansol.local', N'MAIN', 1, 1,
        0, 0, 1, @MiDeptId, N'SMPS_MI', GETUTCDATE(), GETUTCDATE(), GETUTCDATE()
    FROM @EmpSpecs s;

    INSERT INTO dbo.SYS_UserGroupMapping (UserId, GroupId)
    SELECT u.UserId, @EmpAuthGroupId
    FROM dbo.SYS_Users u
    INNER JOIN @EmpSpecs s ON u.UserCode = s.UserCode;

    INSERT INTO dbo.HR_Employees
        (UserId, UserCode, FullName, Email, DepartmentId, DepartmentCode, PositionRole,
         Plant, ContractType, JoinDate, Status, UseFlag, DirectIndirect, DepartmentType, CreatedAt, CreatedBy)
    SELECT
        u.UserId, s.UserCode, s.FullName, LOWER(s.UserCode) + N'@hansol.local', @MiDeptId, N'SMPS_MI', N'MEMBER',
        N'MAIN', N'OFFICIAL', s.JoinDate, 1, 1, s.DirectIndirect, s.DeptType, GETUTCDATE(), N'TEST_MI'
    FROM @EmpSpecs s
    INNER JOIN dbo.SYS_Users u ON u.UserCode = s.UserCode;

    -- 5. Phân ca nhân viên vào 4 nhóm từ 01/12/2026
    INSERT INTO dbo.HR_ShiftGroupMembers (GroupId, UserCode, AssignedDate, UnassignedDate, Note, UseFlag, CreatedAt, CreatedBy)
    VALUES
        (@GrpOD, N'TEST_MI_OD01',  '2026-12-01', NULL,         N'Nhóm MI_OFFICE_DAY', 1, GETDATE(), N'ADMIN'),
        (@GrpOD, N'TEST_MI_OD02',  '2026-12-01', NULL,         N'Nhóm MI_OFFICE_DAY', 1, GETDATE(), N'ADMIN'),
        (@GrpON, N'TEST_MI_ON01',  '2026-12-01', NULL,         N'Nhóm MI_OFFICE_NIGHT', 1, GETDATE(), N'ADMIN'),
        (@GrpON, N'TEST_MI_ON02',  '2026-12-01', NULL,         N'Nhóm MI_OFFICE_NIGHT', 1, GETDATE(), N'ADMIN'),
        (@GrpPD, N'TEST_MI_PD01',  '2026-12-01', NULL,         N'Nhóm MI_PROD_DAY', 1, GETDATE(), N'ADMIN'),
        (@GrpPD, N'TEST_MI_PD02',  '2026-12-01', NULL,         N'Nhóm MI_PROD_DAY', 1, GETDATE(), N'ADMIN'),
        (@GrpPN, N'TEST_MI_PN01',  '2026-12-01', NULL,         N'Nhóm MI_PROD_NIGHT', 1, GETDATE(), N'ADMIN'),
        (@GrpPN, N'TEST_MI_PN02',  '2026-12-01', NULL,         N'Nhóm MI_PROD_NIGHT', 1, GETDATE(), N'ADMIN'),
        -- Kịch bản đảo ca giữa tháng 15/12/2026:
        -- TEST_MI_ROT01: MI_PROD_DAY (01/12-14/12) -> MI_PROD_NIGHT (từ 15/12)
        (@GrpPD, N'TEST_MI_ROT01', '2026-12-01', '2026-12-15', N'Nửa đầu tháng 12 làm Ca Ngày MI_PROD_DAY', 0, GETDATE(), N'ADMIN'),
        (@GrpPN, N'TEST_MI_ROT01', '2026-12-15', NULL,         N'Chuyển sang Ca Đêm MI_PROD_NIGHT từ 15/12/2026', 1, GETDATE(), N'ADMIN'),
        -- TEST_MI_ROT02: MI_PROD_NIGHT (01/12-14/12) -> MI_PROD_DAY (từ 15/12)
        (@GrpPN, N'TEST_MI_ROT02', '2026-12-01', '2026-12-15', N'Nửa đầu tháng 12 làm Ca Đêm MI_PROD_NIGHT', 0, GETDATE(), N'ADMIN'),
        (@GrpPD, N'TEST_MI_ROT02', '2026-12-15', NULL,         N'Chuyển sang Ca Ngày MI_PROD_DAY từ 15/12/2026', 1, GETDATE(), N'ADMIN');

    -- 6. Ghi nhận đầy đủ lịch sử gán nhóm & đảo ca giữa tháng (15/12/2026) trong HR_ShiftGroupHistories
    INSERT INTO dbo.HR_ShiftGroupHistories
        (GroupId, GroupCode, GroupName, ActionType, TargetGroupId, TargetGroupName, OldShiftId, OldShiftName, NewShiftId, NewShiftName,
         EffectiveDate, AffectedUserCodes, AffectedCount, Summary, Note, ChangedBy, ChangedByName, ChangedAt)
    VALUES
        (@GrpOD, N'TEST_MI_OFFICE_DAY',   N'MI_OFFICE_DAY (Văn phòng - Ca Ngày 9.6h)',  'ADD_MEMBERS', NULL, NULL, NULL, NULL, @ShiftOfficeDay,   N'SHIFT_OFFICE_DAY (07:30 - 18:00)',   '2026-12-01', N'TEST_MI_OD01, TEST_MI_OD02', 2, N'Xếp 2 NV Văn phòng MI vào MI_OFFICE_DAY', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpON, N'TEST_MI_OFFICE_NIGHT', N'MI_OFFICE_NIGHT (Văn phòng - Ca Đêm 9.6h)', 'ADD_MEMBERS', NULL, NULL, NULL, NULL, @ShiftOfficeNight, N'SHIFT_OFFICE_NIGHT (20:00 - 05:36)', '2026-12-01', N'TEST_MI_ON01, TEST_MI_ON02', 2, N'Xếp 2 NV Văn phòng MI vào MI_OFFICE_NIGHT', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPD, N'TEST_MI_PROD_DAY',     N'MI_PROD_DAY (Sản xuất - Ca Ngày 8.0h)',     'ADD_MEMBERS', NULL, NULL, NULL, NULL, @ShiftProdDay,     N'SHIFT_PROD_DAY (07:30 - 16:30)',     '2026-12-01', N'TEST_MI_PD01, TEST_MI_PD02, TEST_MI_ROT01', 3, N'Xếp 3 NV Sản xuất MI vào MI_PROD_DAY', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPN, N'TEST_MI_PROD_NIGHT',   N'MI_PROD_NIGHT (Sản xuất - Ca Đêm 8.0h)',    'ADD_MEMBERS', NULL, NULL, NULL, NULL, @ShiftProdNight,   N'SHIFT_PROD_NIGHT (20:00 - 04:00)',   '2026-12-01', N'TEST_MI_PN01, TEST_MI_PN02, TEST_MI_ROT02', 3, N'Xếp 3 NV Sản xuất MI vào MI_PROD_NIGHT', N'Phase 1 MI Test', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPN, N'TEST_MI_PROD_NIGHT',   N'MI_PROD_NIGHT (Sản xuất - Ca Đêm 8.0h)',    'TRANSFER_MEMBERS', @GrpPD, N'MI_PROD_DAY (Sản xuất - Ca Ngày 8.0h)', @ShiftProdDay, N'SHIFT_PROD_DAY (07:30 - 16:30)', @ShiftProdNight, N'SHIFT_PROD_NIGHT (20:00 - 04:00)', '2026-12-15', N'TEST_MI_ROT01', 1, N'Chuyển 1 NV từ [MI_PROD_DAY] -> [MI_PROD_NIGHT] hiệu lực 15/12/2026', N'Đảo ca giữa tháng 12/2026', N'ADMIN', N'Administrator', GETDATE()),
        (@GrpPD, N'TEST_MI_PROD_DAY',     N'MI_PROD_DAY (Sản xuất - Ca Ngày 8.0h)',     'TRANSFER_MEMBERS', @GrpPN, N'MI_PROD_NIGHT (Sản xuất - Ca Đêm 8.0h)', @ShiftProdNight, N'SHIFT_PROD_NIGHT (20:00 - 04:00)', @ShiftProdDay, N'SHIFT_PROD_DAY (07:30 - 16:30)', '2026-12-15', N'TEST_MI_ROT02', 1, N'Chuyển 1 NV từ [MI_PROD_NIGHT] -> [MI_PROD_DAY] hiệu lực 15/12/2026', N'Đảo ca giữa tháng 12/2026', N'ADMIN', N'Administrator', GETDATE());

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

-- Xác minh dữ liệu Phase 1 vừa khởi tạo
SELECT g.GroupId, g.GroupCode, g.GroupName, s.ShiftCode, p.PolicyCode, s.TotalWorkHours,
       (SELECT COUNT(1) FROM dbo.HR_ShiftGroupMembers m WHERE m.GroupId = g.GroupId AND m.UseFlag = 1) AS ActiveMembers
FROM dbo.HR_ShiftGroups g
INNER JOIN dbo.HR_WorkShifts s ON g.ShiftId = s.ShiftId
INNER JOIN dbo.HR_WorkPolicies p ON s.PolicyId = p.PolicyId
WHERE g.GroupCode LIKE N'TEST_MI_%'
ORDER BY g.GroupId;

SELECT m.UserCode, e.DepartmentType, g.GroupCode, s.ShiftCode, p.PolicyCode,
       CONVERT(VARCHAR(10), m.AssignedDate, 120) AS AssignedFrom,
       CONVERT(VARCHAR(10), m.UnassignedDate, 120) AS UnassignedAt, m.UseFlag
FROM dbo.HR_ShiftGroupMembers m
INNER JOIN dbo.HR_ShiftGroups g ON m.GroupId = g.GroupId
INNER JOIN dbo.HR_WorkShifts s ON g.ShiftId = s.ShiftId
INNER JOIN dbo.HR_WorkPolicies p ON s.PolicyId = p.PolicyId
INNER JOIN dbo.HR_Employees e ON m.UserCode = e.UserCode
WHERE m.UserCode LIKE N'TEST_MI_%'
ORDER BY m.UserCode, m.AssignedDate;

SELECT ActionType, GroupCode, CONVERT(VARCHAR(10), EffectiveDate, 120) AS EffDate, AffectedUserCodes, Summary
FROM dbo.HR_ShiftGroupHistories
WHERE GroupCode LIKE N'TEST_MI_%'
ORDER BY HistoryId;
"@

$conn = New-Object System.Data.SqlClient.SqlConnection($cs)
$conn.Open()
try {
    $cmd = $conn.CreateCommand()
    $cmd.CommandTimeout = 60
    $cmd.CommandText = $sql
    $ds = New-Object System.Data.DataSet
    (New-Object System.Data.SqlClient.SqlDataAdapter($cmd)).Fill($ds) | Out-Null
    for ($i = 0; $i -lt $ds.Tables.Count; $i++) {
        Write-Host "`n--- RESULT TABLE $($i + 1) ---"
        $ds.Tables[$i] | Format-Table -AutoSize
    }
} finally {
    $conn.Close()
}
