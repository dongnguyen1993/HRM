-- ==========================================================================================
-- Script: create_locked_users_from_hr_employees.sql
-- Mục đích:
--   Tạo tài khoản SYS_Users cho toàn bộ nhân sự trong HR_Employees chưa có tài khoản:
--     - Lấy thông tin từ HR_Employees (UserCode, FullName, Email, DepartmentId, DepartmentCode, PositionId, Phone)
--     - Nhà máy (Plant): lấy mã mặc định từ SYS_CommonCodes (GroupCode = 'PLANT', mặc định 'HSTH01')
--     - Khu vực (Area): NULL (bỏ trống)
--     - Phòng ban đặt suất ăn (SYS_UserMealDepartments): KHÔNG gán (bỏ trống)
--     - Nhóm phân quyền (SYS_UserGroupMapping): USERS (GroupId = 2002)
--     - Trạng thái (Status): 2 (Đang khóa)
--     - Mật khẩu mặc định: 'Hansol@12345' (BCrypt workFactor 11), MustChangePassword = 1
--     - Đồng bộ liên kết HR_Employees.UserId = SYS_Users.UserId cho các bản ghi chưa gắn UserId
--   Idempotent: Chạy lại nhiều lần an toàn, không ghi đè hoặc sửa các tài khoản đã tồn tại.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @UsersGroupId INT;
    SELECT TOP 1 @UsersGroupId = GroupId
    FROM dbo.SYS_AuthorGroups WITH (NOLOCK)
    WHERE UPPER(LTRIM(RTRIM(GroupName))) IN (N'USERS', N'USER')
    ORDER BY GroupId ASC;

    IF @UsersGroupId IS NULL
    BEGIN
        RAISERROR(N'Không tìm thấy nhóm phân quyền USERS trong bảng dbo.SYS_AuthorGroups!', 16, 1);
    END;

    DECLARE @DefaultPlant NVARCHAR(50);
    SELECT TOP 1 @DefaultPlant = LTRIM(RTRIM(Code))
    FROM dbo.SYS_CommonCodes WITH (NOLOCK)
    WHERE GroupCode = N'PLANT' AND ISNULL(UseFlag, 1) = 1
    ORDER BY SortOrder ASC, CodeId ASC;

    IF NULLIF(@DefaultPlant, N'') IS NULL
        SET @DefaultPlant = N'HSTH01';

    -- BCrypt EnhancedHashPassword('Hansol@12345', workFactor: 11)
    DECLARE @DefaultPasswordHash VARCHAR(255) = '$2a$11$lSvR6ZvCc72Hhk0lxw63uudbJN1VoEdw7SBsB/xmmKt9SWcBlzXlK';

    DECLARE @InsertedUsers TABLE (
        UserId INT NOT NULL,
        UserCode NVARCHAR(50) NOT NULL
    );

    ;WITH Candidates AS (
        SELECT
            e.EmployeeId,
            LTRIM(RTRIM(e.UserCode)) AS CleanUserCode,
            LTRIM(RTRIM(e.FullName)) AS CleanFullName,
            NULLIF(LTRIM(RTRIM(ISNULL(e.Email, ''))), '') AS RawEmail,
            e.DepartmentId,
            NULLIF(LTRIM(RTRIM(ISNULL(e.DepartmentCode, N''))), N'') AS CleanDeptCode,
            e.PositionId,
            NULLIF(LTRIM(RTRIM(ISNULL(e.Phone, N''))), N'') AS CleanPhone,
            ROW_NUMBER() OVER (PARTITION BY LTRIM(RTRIM(e.UserCode)) ORDER BY e.EmployeeId ASC) AS Rn
        FROM dbo.HR_Employees e WITH (NOLOCK)
        WHERE ISNULL(e.UseFlag, 1) = 1
          AND NULLIF(LTRIM(RTRIM(ISNULL(e.UserCode, N''))), N'') IS NOT NULL
          AND NOT EXISTS (
              SELECT 1
              FROM dbo.SYS_Users u WITH (NOLOCK)
              WHERE LTRIM(RTRIM(u.UserCode)) = LTRIM(RTRIM(e.UserCode))
          )
    ),
    Prepared AS (
        SELECT
            c.EmployeeId,
            c.CleanUserCode,
            COALESCE(NULLIF(c.CleanFullName, N''), c.CleanUserCode) AS FinalFullName,
            CASE
                WHEN c.RawEmail IS NOT NULL
                 AND NOT EXISTS (
                     SELECT 1 FROM dbo.SYS_Users u2 WITH (NOLOCK)
                     WHERE LOWER(LTRIM(RTRIM(u2.Email))) = LOWER(c.RawEmail)
                 )
                 AND COUNT(*) OVER (PARTITION BY LOWER(c.RawEmail)) = 1
                THEN c.RawEmail
                WHEN NOT EXISTS (
                     SELECT 1 FROM dbo.SYS_Users u3 WITH (NOLOCK)
                     WHERE LOWER(LTRIM(RTRIM(u3.Email))) = LOWER(c.CleanUserCode + '@hansol.com')
                 )
                THEN c.CleanUserCode + '@hansol.com'
                ELSE c.CleanUserCode + '.emp@hansol.com'
            END AS FinalEmail,
            c.DepartmentId,
            c.CleanDeptCode,
            c.PositionId,
            c.CleanPhone
        FROM Candidates c
        WHERE c.Rn = 1
    )
    INSERT INTO dbo.SYS_Users (
        SecureId,
        UserCode,
        PasswordHash,
        FullName,
        Email,
        Status,
        Plant,
        Area,
        DepartmentId,
        DepartmentCode,
        PositionId,
        Phone,
        MustChangePassword,
        Comment,
        UseFlag,
        CreatedAt,
        CreatedBy
    )
    OUTPUT inserted.UserId, inserted.UserCode
    INTO @InsertedUsers (UserId, UserCode)
    SELECT
        NEWID(),
        p.CleanUserCode,
        @DefaultPasswordHash,
        p.FinalFullName,
        p.FinalEmail,
        2,              -- Status = 2: Đang khóa
        @DefaultPlant,  -- Nhà máy chuẩn theo SYS_CommonCodes (HSTH01)
        NULL,           -- Area: Bỏ trống khu vực
        p.DepartmentId,
        p.CleanDeptCode,
        p.PositionId,
        p.CleanPhone,
        1,              -- MustChangePassword = 1 (đổi MK khi đăng nhập lần đầu)
        NULL,           -- Comment: Bỏ trống (không kích hoạt cảnh báo sai MK 5 lần)
        1,              -- UseFlag = 1
        GETUTCDATE(),
        N'SYSTEM_HR_SYNC'
    FROM Prepared p;

    -- Gán nhóm phân quyền = USERS (GroupId = 2002) cho toàn bộ user vừa tạo
    INSERT INTO dbo.SYS_UserGroupMapping (UserId, GroupId)
    SELECT iu.UserId, @UsersGroupId
    FROM @InsertedUsers iu
    WHERE NOT EXISTS (
        SELECT 1
        FROM dbo.SYS_UserGroupMapping m WITH (NOLOCK)
        WHERE m.UserId = iu.UserId AND m.GroupId = @UsersGroupId
    );

    -- Không thêm bản ghi nào vào SYS_UserMealDepartments (phòng ban đặt suất ăn bỏ trống)

    -- Liên kết ngược HR_Employees.UserId = SYS_Users.UserId cho các nhân viên chưa có UserId
    UPDATE e
    SET e.UserId = u.UserId
    FROM dbo.HR_Employees e
    INNER JOIN dbo.SYS_Users u ON LTRIM(RTRIM(u.UserCode)) = LTRIM(RTRIM(e.UserCode))
    WHERE e.UserId IS NULL;

    DECLARE @LinkedCount INT = @@ROWCOUNT;
    DECLARE @CreatedCount INT = (SELECT COUNT(1) FROM @InsertedUsers);

    COMMIT TRANSACTION;

    SELECT
        @CreatedCount AS NewlyCreatedUsers,
        @UsersGroupId AS AssignedGroupId,
        @DefaultPlant AS AssignedPlant,
        @LinkedCount AS HrEmployeesLinked;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    RAISERROR(@ErrMsg, 16, 1);
END CATCH;
GO
