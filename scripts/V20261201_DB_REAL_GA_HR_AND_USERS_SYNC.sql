-- ==========================================================================================
-- SCRIPT DEPLOYMENT CƠ SỞ DỮ LIỆU LÊN MÔI TRƯỜNG DB_REAL (PRODUCTION)
-- Tên file: V20261201_DB_REAL_GA_HR_AND_USERS_SYNC.sql
-- Ngày tạo: 2026-12-01
-- Mục đích: Đồng bộ toàn bộ thay đổi kiến trúc Phòng ban GA, Phòng ban HR, Users, Timesheet & Menu HR lên DB_REAL:
--   PHẦN 1: Tách GA_Departments khỏi HR_Departments, ánh xạ lại SYS_Users.MealDepartmentId /
--           MealDepartmentCode & HR_Employees.MealDepartmentId, và xóa các dòng DeptType='GA' khỏi HR_Departments.
--   PHẦN 2: DROP & dựng lại bảng dbo.HR_Departments chuẩn từ
--           SELECT DISTINCT DepartmentLarge, DepartmentSmall FROM dbo.HR_Employees
--           (Cấp 1 + Cấp 2 + Division 'OFFICE'/'PROD'), ánh xạ lại HR_Employees, SYS_Users, HR_OtRegistrations.
--   PHẦN 3: Thêm cột DepartmentType ('Văn phòng' / 'Sản xuất') vào dbo.HR_Employees,
--           cập nhật dbo.VW_HR_Employees và dbo.sp_CalculateTimesheetEngine.
--   PHẦN 4: Sắp xếp lại SortOrder menu phân hệ HR theo 4 bước nghiệp vụ.
-- Nguyên tắc an toàn: IDEMPOTENT (chạy trên DB_REAL đang có dữ liệu cũ 2006..2028 đều an toàn).
-- ==========================================================================================

PRINT N'================================================================================';
PRINT N'=== BẮT ĐẦU DEPLOYMENT DB_REAL: GA + HR + EMPLOYEE TYPE + MENU ORDER ===';
PRINT N'================================================================================';
GO

-- [PHẦN 1/4] TÁCH GA_DEPARTMENTS & CHUYỂN ĐỔI SYS_USERS.MEALDEPARTMENTID
-- ==========================================================================================
-- Migration: V20261201_03__Separate_GA_Departments_From_HR_Departments.sql
-- Purpose:
--   1. Mở rộng dbo.GA_Departments với ParentDepartmentId, Level & Index phục vụ quản lý cây GA (3003_GA_DEPARTMENTS).
--   2. Đồng bộ bảo toàn mọi phòng ban DeptType = 'GA' còn thiếu (trừ DIV_GA) từ dbo.HR_Departments sang dbo.GA_Departments.
--   3. Cập nhật lại SYS_Users.MealDepartmentId (và HR_Employees.MealDepartmentId) theo dbo.GA_Departments.Id.
--   4. Xóa bỏ hoàn toàn các bản ghi DeptType = 'GA' khỏi dbo.HR_Departments để HR_Departments chỉ chứa dữ liệu HR.
-- Script hoàn toàn Idempotent.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Batch 1: Đảm bảo dbo.GA_Departments có đủ cột phân cấp & index
IF COL_LENGTH('dbo.GA_Departments', 'ParentDepartmentId') IS NULL
BEGIN
    ALTER TABLE dbo.GA_Departments ADD ParentDepartmentId INT NULL;
END;

IF COL_LENGTH('dbo.GA_Departments', 'Level') IS NULL
BEGIN
    ALTER TABLE dbo.GA_Departments ADD [Level] INT NOT NULL CONSTRAINT DF_GA_Departments_Level DEFAULT (1);
END;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_GA_Departments_Code' AND object_id = OBJECT_ID('dbo.GA_Departments'))
BEGIN
    CREATE NONCLUSTERED INDEX IX_GA_Departments_Code ON dbo.GA_Departments (DepartmentCode);
END;

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_GA_Departments_Parent' AND object_id = OBJECT_ID('dbo.GA_Departments'))
BEGIN
    CREATE NONCLUSTERED INDEX IX_GA_Departments_Parent ON dbo.GA_Departments (ParentDepartmentId);
END;
GO

-- Batch 2: Đồng bộ dữ liệu GA -> ánh xạ lại MealDepartmentId -> dọn sạch DeptType = 'GA' khỏi HR_Departments
BEGIN TRANSACTION;

BEGIN TRY
    IF OBJECT_ID('dbo.HR_Departments', 'U') IS NOT NULL
    BEGIN
        -- 1. Chuyển bất kỳ phòng ban GA nào bên HR_Departments (ngoại trừ DIV_GA) chưa có bên GA_Departments sang GA_Departments
        INSERT INTO dbo.GA_Departments (
            DepartmentCode, DepartmentName, ParentDepartmentId, [Level],
            Plant, DefaultRepresentative, Status, Note, SortOrder, CreatedAt, CreatedBy
        )
        SELECT
            LTRIM(RTRIM(h.DepartmentCode)),
            h.DepartmentName,
            NULL,
            1,
            h.Plant,
            h.DefaultRepresentative,
            CASE WHEN ISNULL(h.UseFlag, 1) = 1 THEN 'ACTIVE' ELSE 'INACTIVE' END,
            h.Comment,
            ISNULL(h.SortOrder, 0),
            ISNULL(h.CreatedAt, GETDATE()),
            COALESCE(h.CreatedBy, 'MIGRATION_GA_SEPARATE')
        FROM dbo.HR_Departments h
        WHERE h.DeptType = 'GA'
          AND UPPER(LTRIM(RTRIM(h.DepartmentCode))) NOT IN ('DIV_GA', 'DIV_MEAL')
          AND NOT EXISTS (
              SELECT 1 FROM dbo.GA_Departments g
              WHERE UPPER(LTRIM(RTRIM(g.DepartmentCode))) = UPPER(LTRIM(RTRIM(h.DepartmentCode)))
          );

        -- 2. Chuẩn hóa Level = 1 cho các node cấp gốc của GA_Departments nếu chưa gán
        UPDATE dbo.GA_Departments
        SET [Level] = 1
        WHERE ParentDepartmentId IS NULL AND ISNULL([Level], 0) <= 0;

        -- 3. Đồng bộ lại MealDepartmentId trên SYS_Users theo Id thực của dbo.GA_Departments
        IF OBJECT_ID('dbo.SYS_Users', 'U') IS NOT NULL
        BEGIN
            UPDATE u
            SET u.MealDepartmentId = COALESCE(gdByCode.Id, gdByOldId.Id, u.MealDepartmentId),
                u.MealDepartmentCode = COALESCE(
                    NULLIF(LTRIM(RTRIM(u.MealDepartmentCode)), N''),
                    gdByOldId.DepartmentCode,
                    hdOld.DepartmentCode
                )
            FROM dbo.SYS_Users u
            LEFT JOIN dbo.HR_Departments hdOld WITH (NOLOCK)
                ON u.MealDepartmentId = hdOld.DepartmentId
               AND hdOld.DeptType = 'GA'
            OUTER APPLY (
                SELECT TOP 1 g.Id
                FROM dbo.GA_Departments g WITH (NOLOCK)
                WHERE u.MealDepartmentCode IS NOT NULL
                  AND LTRIM(RTRIM(u.MealDepartmentCode)) <> ''
                  AND UPPER(LTRIM(RTRIM(g.DepartmentCode))) = UPPER(LTRIM(RTRIM(
                      CASE WHEN CHARINDEX(',', u.MealDepartmentCode) > 0
                           THEN LEFT(u.MealDepartmentCode, CHARINDEX(',', u.MealDepartmentCode) - 1)
                           ELSE u.MealDepartmentCode
                      END
                  )))
                ORDER BY CASE WHEN g.Status = 'ACTIVE' THEN 0 ELSE 1 END, g.Id ASC
            ) gdByCode
            OUTER APPLY (
                SELECT TOP 1 g.Id, g.DepartmentCode
                FROM dbo.GA_Departments g WITH (NOLOCK)
                WHERE hdOld.DepartmentCode IS NOT NULL
                  AND UPPER(LTRIM(RTRIM(g.DepartmentCode))) = UPPER(LTRIM(RTRIM(hdOld.DepartmentCode)))
                ORDER BY CASE WHEN g.Status = 'ACTIVE' THEN 0 ELSE 1 END, g.Id ASC
            ) gdByOldId
            WHERE u.MealDepartmentId IS NOT NULL
               OR (u.MealDepartmentCode IS NOT NULL AND LTRIM(RTRIM(u.MealDepartmentCode)) <> '');

            -- Phòng hờ: nếu có SYS_Users nào đang trỏ DepartmentId nhầm vào dòng DeptType = 'GA' bên HR_Departments thì map về bản ghi HR tương ứng
            UPDATE u
            SET u.DepartmentId = hrCorrect.DepartmentId,
                u.DepartmentCode = COALESCE(NULLIF(LTRIM(RTRIM(u.DepartmentCode)), N''), hrCorrect.DepartmentCode)
            FROM dbo.SYS_Users u
            INNER JOIN dbo.HR_Departments hrGa WITH (NOLOCK)
                ON u.DepartmentId = hrGa.DepartmentId
               AND hrGa.DeptType = 'GA'
            OUTER APPLY (
                SELECT TOP 1 h.DepartmentId, h.DepartmentCode
                FROM dbo.HR_Departments h WITH (NOLOCK)
                WHERE ISNULL(h.DeptType, 'HR') = 'HR'
                  AND (
                      (u.DepartmentCode IS NOT NULL AND UPPER(LTRIM(RTRIM(h.DepartmentCode))) = UPPER(LTRIM(RTRIM(u.DepartmentCode))))
                      OR UPPER(LTRIM(RTRIM(h.DepartmentCode))) = UPPER(LTRIM(RTRIM(CONCAT('DEPT_', hrGa.DepartmentCode))))
                  )
                ORDER BY h.UseFlag DESC, h.DepartmentId ASC
            ) hrCorrect;
        END;

        -- 4. Đồng bộ lại MealDepartmentId trên HR_Employees nếu có
        IF OBJECT_ID('dbo.HR_Employees', 'U') IS NOT NULL
        BEGIN
            UPDATE e
            SET e.MealDepartmentId = COALESCE(gdByCode.Id, gdByOldId.Id, e.MealDepartmentId)
            FROM dbo.HR_Employees e
            LEFT JOIN dbo.HR_Departments hdOld WITH (NOLOCK)
                ON e.MealDepartmentId = hdOld.DepartmentId
               AND hdOld.DeptType = 'GA'
            OUTER APPLY (
                SELECT TOP 1 g.Id
                FROM dbo.GA_Departments g WITH (NOLOCK)
                WHERE e.MealDepartmentCode IS NOT NULL
                  AND LTRIM(RTRIM(e.MealDepartmentCode)) <> ''
                  AND UPPER(LTRIM(RTRIM(g.DepartmentCode))) = UPPER(LTRIM(RTRIM(
                      CASE WHEN CHARINDEX(',', e.MealDepartmentCode) > 0
                           THEN LEFT(e.MealDepartmentCode, CHARINDEX(',', e.MealDepartmentCode) - 1)
                           ELSE e.MealDepartmentCode
                      END
                  )))
                ORDER BY g.Id ASC
            ) gdByCode
            OUTER APPLY (
                SELECT TOP 1 g.Id
                FROM dbo.GA_Departments g WITH (NOLOCK)
                WHERE hdOld.DepartmentCode IS NOT NULL
                  AND UPPER(LTRIM(RTRIM(g.DepartmentCode))) = UPPER(LTRIM(RTRIM(hdOld.DepartmentCode)))
                ORDER BY g.Id ASC
            ) gdByOldId
            WHERE e.MealDepartmentId IS NOT NULL
               OR (e.MealDepartmentCode IS NOT NULL AND LTRIM(RTRIM(e.MealDepartmentCode)) <> '');
        END;

        -- 5. Xóa bỏ hoàn toàn các bản ghi DeptType = 'GA' khỏi dbo.HR_Departments
        DELETE FROM dbo.HR_Departments
        WHERE DeptType = 'GA';
    END;

    COMMIT TRANSACTION;
    PRINT N'[MIGRATION] V20261201_03__Separate_GA_Departments_From_HR_Departments thành công.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    DECLARE @ErrSev INT = ERROR_SEVERITY();
    DECLARE @ErrState INT = ERROR_STATE();
    RAISERROR(@ErrMsg, @ErrSev, @ErrState);
END CATCH;
GO

GO
-- [PHẦN 2/4] DỰNG LẠI BẢNG HR_DEPARTMENTS TỪ HR_EMPLOYEES
-- ==========================================================================================
-- Migration: V20261201_04__Rebuild_HR_Departments_From_Employees.sql
-- Purpose:
--   1. DROP TABLE [dbo].[HR_Departments] và tạo lại cấu trúc bảng chuẩn từ đầu (Identity = 1).
--   2. Khởi tạo toàn bộ danh mục Phòng ban HR (DeptType = 'HR') trực tiếp từ dữ liệu thực tế:
--      SELECT DISTINCT DepartmentLarge, DepartmentSmall FROM dbo.HR_Employees
--      - Cấp 1 (Level = 1): Các DepartmentLarge duy nhất.
--      - Cấp 2 (Level = 2): Các DepartmentSmall khác DepartmentLarge (thuộc đúng cha DepartmentLarge).
--      - Gán sẵn Division ('OFFICE' / 'PROD') phục vụ Engine chấm công & hiển thị.
--   3. Đồng bộ lại DepartmentId & DepartmentCode cho toàn bộ dbo.HR_Employees và dbo.SYS_Users.
-- Script hoàn toàn Idempotent.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Batch 1: DROP & CREATE lại từ đầu bảng dbo.HR_Departments
IF OBJECT_ID('dbo.HR_Departments', 'U') IS NOT NULL
BEGIN
    DROP TABLE [dbo].[HR_Departments];
END;
GO

CREATE TABLE [dbo].[HR_Departments] (
    [DepartmentId]          INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    [DepartmentCode]        NVARCHAR(50)  NOT NULL UNIQUE,
    [DepartmentName]        NVARCHAR(150) NOT NULL,
    [ParentDepartmentId]    INT           NULL,
    [DeptType]              NVARCHAR(20)  NOT NULL CONSTRAINT [DF_HR_Departments_DeptType] DEFAULT ('HR'),
    [Level]                 INT           NOT NULL CONSTRAINT [DF_HR_Departments_Level] DEFAULT (1),
    [SortOrder]             INT           NOT NULL CONSTRAINT [DF_HR_Departments_SortOrder] DEFAULT (0),
    [UseFlag]               INT           NOT NULL CONSTRAINT [DF_HR_Departments_UseFlag] DEFAULT (1),
    [Comment]               NVARCHAR(255) NULL,
    [Plant]                 NVARCHAR(50)  NULL,
    [Division]              NVARCHAR(30)  NULL,
    [ManagerUserCode]       NVARCHAR(50)  NULL,
    [DefaultRepresentative] NVARCHAR(100) NULL,
    [CreatedAt]             DATETIME2(7)  NOT NULL CONSTRAINT [DF_HR_Departments_CreatedAt] DEFAULT (GETDATE()),
    [CreatedBy]             NVARCHAR(50)  NULL,
    [UpdatedAt]             DATETIME2(7)  NULL,
    [UpdatedBy]             NVARCHAR(50)  NULL
);
CREATE NONCLUSTERED INDEX [IX_Departments_Code]   ON [dbo].[HR_Departments] ([DepartmentCode]);
CREATE NONCLUSTERED INDEX [IX_Departments_Parent] ON [dbo].[HR_Departments] ([ParentDepartmentId]);
GO

-- Batch 2: Xây dựng cây phòng ban từ DISTINCT (DepartmentLarge, DepartmentSmall) trong HR_Employees
BEGIN TRANSACTION;

BEGIN TRY
    IF OBJECT_ID('dbo.HR_Employees', 'U') IS NOT NULL
    BEGIN
        -- 1. Chuẩn hóa bảng tạm các DepartmentLarge duy nhất (Cấp 1)
        ;WITH DistinctLarge AS (
            SELECT
                LTRIM(RTRIM(e.DepartmentLarge)) AS DeptLarge,
                MAX(NULLIF(LTRIM(RTRIM(e.Plant)), N'')) AS SamplePlant,
                COUNT(1) AS EmpCount
            FROM dbo.HR_Employees e
            WHERE NULLIF(LTRIM(RTRIM(e.DepartmentLarge)), N'') IS NOT NULL
            GROUP BY LTRIM(RTRIM(e.DepartmentLarge))
        )
        INSERT INTO dbo.HR_Departments (
            DepartmentCode,
            DepartmentName,
            ParentDepartmentId,
            DeptType,
            [Level],
            SortOrder,
            UseFlag,
            Plant,
            Division,
            CreatedAt,
            CreatedBy
        )
        SELECT
            CASE UPPER(dl.DeptLarge)
                WHEN N'ACCOUNTING'         THEN N'ACC'
                WHEN N'IMPORT-EXPORT'      THEN N'IMPORT_EXPORT'
                WHEN N'TECHNOLOGY PRODUCT' THEN N'TECH_PRODUCT'
                WHEN N'WARE HOUSE'         THEN N'WARE_HOUSE'
                ELSE UPPER(REPLACE(REPLACE(dl.DeptLarge, N' ', N'_'), N'-', N'_'))
            END AS DepartmentCode,
            dl.DeptLarge AS DepartmentName,
            NULL AS ParentDepartmentId,
            'HR' AS DeptType,
            1 AS [Level],
            ROW_NUMBER() OVER (ORDER BY dl.DeptLarge ASC) * 10 AS SortOrder,
            1 AS UseFlag,
            COALESCE(dl.SamplePlant, N'MAIN') AS Plant,
            CASE UPPER(dl.DeptLarge)
                WHEN N'ACCOUNTING'    THEN N'OFFICE'
                WHEN N'EHS'           THEN N'OFFICE'
                WHEN N'GA'            THEN N'OFFICE'
                WHEN N'HR'            THEN N'OFFICE'
                WHEN N'IMPORT-EXPORT' THEN N'OFFICE'
                WHEN N'IT'            THEN N'OFFICE'
                WHEN N'PLANNING'      THEN N'OFFICE'
                WHEN N'PURCHASING'    THEN N'OFFICE'
                WHEN N'SALES'         THEN N'OFFICE'
                ELSE N'PROD'
            END AS Division,
            GETDATE(),
            'MIGRATION_REBUILD'
        FROM DistinctLarge dl
        ORDER BY dl.DeptLarge ASC;

        -- 2. Khởi tạo các bộ phận con cấp 2 (DepartmentSmall khác DepartmentLarge)
        ;WITH DistinctChildren AS (
            SELECT
                LTRIM(RTRIM(e.DepartmentLarge)) AS DeptLarge,
                LTRIM(RTRIM(e.DepartmentSmall)) AS DeptSmall,
                MAX(NULLIF(LTRIM(RTRIM(e.Plant)), N'')) AS SamplePlant
            FROM dbo.HR_Employees e
            WHERE NULLIF(LTRIM(RTRIM(e.DepartmentLarge)), N'') IS NOT NULL
              AND NULLIF(LTRIM(RTRIM(e.DepartmentSmall)), N'') IS NOT NULL
              AND UPPER(LTRIM(RTRIM(e.DepartmentSmall))) <> UPPER(LTRIM(RTRIM(e.DepartmentLarge)))
            GROUP BY LTRIM(RTRIM(e.DepartmentLarge)), LTRIM(RTRIM(e.DepartmentSmall))
        ),
        ResolvedChildren AS (
            SELECT
                p.DepartmentId AS ParentDepartmentId,
                p.DepartmentCode AS ParentCode,
                p.SortOrder AS ParentSortOrder,
                p.Division AS ParentDivision,
                dc.DeptLarge,
                dc.DeptSmall,
                COALESCE(dc.SamplePlant, p.Plant, N'MAIN') AS Plant,
                UPPER(REPLACE(REPLACE(dc.DeptSmall, N' ', N'_'), N'-', N'_')) AS CleanSmall,
                ROW_NUMBER() OVER (PARTITION BY p.DepartmentId ORDER BY dc.DeptSmall ASC) AS ChildIdx
            FROM DistinctChildren dc
            INNER JOIN dbo.HR_Departments p
                ON UPPER(p.DepartmentName) = UPPER(dc.DeptLarge)
               AND p.ParentDepartmentId IS NULL
               AND p.DeptType = 'HR'
        )
        INSERT INTO dbo.HR_Departments (
            DepartmentCode,
            DepartmentName,
            ParentDepartmentId,
            DeptType,
            [Level],
            SortOrder,
            UseFlag,
            Plant,
            Division,
            CreatedAt,
            CreatedBy
        )
        SELECT
            CASE
                WHEN LEFT(rc.CleanSmall, LEN(rc.ParentCode) + 1) = rc.ParentCode + N'_'
                    THEN rc.CleanSmall
                ELSE rc.ParentCode + N'_' + rc.CleanSmall
            END AS DepartmentCode,
            rc.DeptSmall AS DepartmentName,
            rc.ParentDepartmentId,
            'HR' AS DeptType,
            2 AS [Level],
            rc.ParentSortOrder + rc.ChildIdx AS SortOrder,
            1 AS UseFlag,
            rc.Plant,
            CASE
                WHEN UPPER(rc.DeptSmall) = N'OFFICE PRODUCT' THEN N'OFFICE'
                ELSE rc.ParentDivision
            END AS Division,
            GETDATE(),
            'MIGRATION_REBUILD'
        FROM ResolvedChildren rc
        ORDER BY rc.ParentSortOrder ASC, rc.ChildIdx ASC;

        -- 3. Đồng bộ lại DepartmentId & DepartmentCode trên toàn bộ dbo.HR_Employees theo đúng cặp (DepartmentLarge, DepartmentSmall)
        UPDATE e
        SET e.DepartmentId = targetDept.DepartmentId,
            e.DepartmentCode = targetDept.DepartmentCode
        FROM dbo.HR_Employees e
        OUTER APPLY (
            SELECT TOP 1 p.DepartmentId, p.DepartmentCode
            FROM dbo.HR_Departments p WITH (NOLOCK)
            WHERE p.DeptType = 'HR'
              AND p.ParentDepartmentId IS NULL
              AND UPPER(p.DepartmentName) = UPPER(LTRIM(RTRIM(e.DepartmentLarge)))
        ) parentDept
        OUTER APPLY (
            SELECT TOP 1 c.DepartmentId, c.DepartmentCode
            FROM dbo.HR_Departments c WITH (NOLOCK)
            WHERE c.DeptType = 'HR'
              AND c.ParentDepartmentId = parentDept.DepartmentId
              AND UPPER(c.DepartmentName) = UPPER(LTRIM(RTRIM(e.DepartmentSmall)))
        ) childDept
        CROSS APPLY (
            SELECT
                COALESCE(childDept.DepartmentId, parentDept.DepartmentId) AS DepartmentId,
                COALESCE(childDept.DepartmentCode, parentDept.DepartmentCode) AS DepartmentCode
        ) targetDept
        WHERE targetDept.DepartmentId IS NOT NULL;

        -- 4. Đồng bộ lại DepartmentId & DepartmentCode trên dbo.SYS_Users
        IF OBJECT_ID('dbo.SYS_Users', 'U') IS NOT NULL
        BEGIN
            -- 4a. User là nhân viên thật trong HR_Employees -> lấy trực tiếp phòng ban chuẩn của nhân viên đó
            UPDATE u
            SET u.DepartmentId = e.DepartmentId,
                u.DepartmentCode = e.DepartmentCode
            FROM dbo.SYS_Users u
            INNER JOIN dbo.HR_Employees e WITH (NOLOCK) ON u.UserCode = e.UserCode
            WHERE e.DepartmentId IS NOT NULL;

            -- 4b. User hệ thống thuần không nằm trong HR_Employees (ADMIN -> IT, 1200602 -> HR, v.v.)
            UPDATE u
            SET u.DepartmentId = mapped.DepartmentId,
                u.DepartmentCode = mapped.DepartmentCode
            FROM dbo.SYS_Users u
            OUTER APPLY (
                SELECT TOP 1 d.DepartmentId, d.DepartmentCode
                FROM dbo.HR_Departments d WITH (NOLOCK)
                WHERE d.DeptType = 'HR'
                  AND (
                      d.DepartmentCode = LTRIM(RTRIM(u.DepartmentCode))
                      OR (u.DepartmentCode LIKE 'DEPT_%' AND d.DepartmentCode = SUBSTRING(LTRIM(RTRIM(u.DepartmentCode)), 6, 50))
                      OR (UPPER(LTRIM(RTRIM(u.DepartmentCode))) = 'DEPT_ACC' AND d.DepartmentCode = 'ACC')
                      OR (UPPER(LTRIM(RTRIM(u.DepartmentCode))) = 'DEPT_EXIM' AND d.DepartmentCode = 'IMPORT_EXPORT')
                  )
                ORDER BY d.[Level] ASC, d.DepartmentId ASC
            ) mapped
            WHERE NOT EXISTS (SELECT 1 FROM dbo.HR_Employees e WITH (NOLOCK) WHERE e.UserCode = u.UserCode)
              AND mapped.DepartmentId IS NOT NULL;

            -- 4c. User hệ thống không thuộc phòng ban nào (vd DEPT_SECURITY) -> gỡ DepartmentId cũ đã bị drop
            UPDATE u
            SET u.DepartmentId = NULL
            FROM dbo.SYS_Users u
            WHERE u.DepartmentId IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM dbo.HR_Departments d WITH (NOLOCK) WHERE d.DepartmentId = u.DepartmentId);
        END;

        -- 5. Đồng bộ lại DepartmentCode trên dbo.HR_OtRegistrations cho nhân viên có hồ sơ HR_Employees
        IF OBJECT_ID('dbo.HR_OtRegistrations', 'U') IS NOT NULL
        BEGIN
            UPDATE ot
            SET ot.DepartmentCode = e.DepartmentCode
            FROM dbo.HR_OtRegistrations ot
            INNER JOIN dbo.HR_Employees e WITH (NOLOCK) ON ot.UserCode = e.UserCode
            WHERE e.DepartmentCode IS NOT NULL
              AND ISNULL(ot.DepartmentCode, N'') <> e.DepartmentCode;
        END;
    END;

    COMMIT TRANSACTION;
    PRINT N'[MIGRATION] V20261201_04__Rebuild_HR_Departments_From_Employees thành công.';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    DECLARE @ErrMsg NVARCHAR(4000) = ERROR_MESSAGE();
    DECLARE @ErrSev INT = ERROR_SEVERITY();
    DECLARE @ErrState INT = ERROR_STATE();
    RAISERROR(@ErrMsg, @ErrSev, @ErrState);
END CATCH;
GO

GO
-- [PHẦN 3/4] THÊM CỘT DEPARTMENTTYPE (VĂN PHÒNG / SẢN XUẤT) & CẬP NHẬT VIEW + SP
-- ==========================================================================================
-- Migration: V20261201_06__Add_Employee_DepartmentType_And_Update_View_SP.sql
-- Purpose:
--   1. Thêm cột DepartmentType NVARCHAR(30) NULL ("Loại bộ phận": N'Văn phòng' / N'Sản xuất')
--      vào bảng dbo.HR_Employees để phân định ca hành chính / ca sản xuất độc lập theo từng nhân viên.
--   2. Khởi tạo giá trị ban đầu từ dbo.HR_Departments.Division ('OFFICE' -> N'Văn phòng', 'PROD' -> N'Sản xuất').
--   3. Cập nhật View dbo.VW_HR_Employees bổ sung cột e.DepartmentType.
--   4. Cập nhật Stored Procedure dbo.sp_CalculateTimesheetEngine ưu tiên đọc e.DepartmentType
--      trước khi fallback sang HR_Departments.Division.
-- Script hoàn toàn Idempotent.
-- ==========================================================================================

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Batch 1: Bổ sung cột DepartmentType và chuẩn hóa dữ liệu ban đầu trên dbo.HR_Employees
IF COL_LENGTH('dbo.HR_Employees', 'DepartmentType') IS NULL
BEGIN
    ALTER TABLE [dbo].[HR_Employees] ADD [DepartmentType] NVARCHAR(30) NULL;
END;
GO

UPDATE e
SET e.DepartmentType = CASE
    WHEN UPPER(LTRIM(RTRIM(ISNULL(d.Division, N'')))) = N'OFFICE' THEN N'Văn phòng'
    WHEN UPPER(LTRIM(RTRIM(ISNULL(d.Division, N'')))) = N'PROD'   THEN N'Sản xuất'
    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentLarge, N'')))) IN (
        N'ACCOUNTING', N'EHS', N'GA', N'HR', N'IMPORT-EXPORT',
        N'IT', N'PLANNING', N'PURCHASING', N'SALES'
    ) THEN N'Văn phòng'
    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentSmall, N'')))) = N'OFFICE PRODUCT' THEN N'Văn phòng'
    ELSE N'Sản xuất'
END
FROM dbo.HR_Employees e
LEFT JOIN dbo.HR_Departments d WITH (NOLOCK)
    ON e.DepartmentId = d.DepartmentId
    OR (e.DepartmentId IS NULL AND e.DepartmentCode IS NOT NULL AND e.DepartmentCode = d.DepartmentCode)
WHERE NULLIF(LTRIM(RTRIM(ISNULL(e.DepartmentType, N''))), N'') IS NULL;
GO

-- Batch 2: Cập nhật View dbo.VW_HR_Employees (bổ sung cột DepartmentType)
CREATE OR ALTER VIEW [dbo].[VW_HR_Employees] AS
SELECT
    e.EmployeeId,
    u.UserId AS UserId,
    e.UserCode,
    e.FullName,
    e.Email,
    e.PersonalEmail,
    e.IdentityNumber,
    e.IdentityIssueDate,
    e.IdentityIssuePlace,
    e.BirthDate,
    e.Gender,
    e.Phone,
    e.Religion,
    e.Nation,
    e.PlaceOfBirth,
    e.PermanentAddress,
    e.TemporaryAddress,
    e.MaritalStatus,
    e.ProfileRecordStatus,
    e.Avatar,

    -- Gia đình & Liên hệ khẩn cấp
    e.HouseholdHeadName,
    e.HouseholdHeadDob,
    e.HouseholdHeadGender,
    e.HouseholdRelation,
    e.EmergencyContactName,
    e.EmergencyContactPhone,

    -- Học vấn & Chuyên môn
    e.EducationLevel,
    e.SchoolName,
    e.Major,
    e.Experience,

    -- Tổ chức & Chức vụ
    e.DepartmentId,
    COALESCE(d.DepartmentCode, e.DepartmentCode) AS DepartmentCode,
    d.DepartmentName,
    e.DepartmentSmall,
    e.DepartmentLarge,
    e.DepartmentDetail,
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
    e.JobLevel,
    e.PositionGrade,
    e.PositionRole,
    e.Qualification,
    e.DirectIndirect,
    e.Plant,
    e.Area,
    e.ManagerUserCode,
    m.FullName AS ManagerName,
    e.VendorName,

    -- Hợp đồng, Thử việc, Thôi việc & Kỷ luật
    e.ContractType,
    e.LaborContractNo,
    e.ProbationContractNo,
    e.ContractAppendixNo,
    e.JoinDate,
    e.ProbationDuration,
    e.ProbationEndDate,
    e.Contract1StartDate,
    e.Contract1EndDate,
    e.Contract2StartDate,
    e.Contract2EndDate,
    e.Contract3StartDate,
    e.Contract3EndDateNote,
    e.ContractEndDate,
    e.ResignDate,
    e.ResignDecisionNo,
    e.ResignReason,
    e.ResignEffectiveDate,
    e.ResignNote,
    e.DisciplinaryNoticeCount,

    -- Thuế, BHXH & Ngân hàng
    e.TaxCode,
    e.SocialInsuranceNo,
    e.HealthInsuranceHospital,
    e.HealthInsuranceHospitalCode,
    e.BankName,
    e.BankAccountNumber,

    -- Chế độ con nhỏ
    e.IsPregnant,
    e.HasYoungChild,
    e.MaternityStartDate,
    e.MaternityEndDate,
    e.ChildCareStartDate,
    e.ChildCareEndDate,
    e.Child1Name,
    e.Child1Dob,
    e.Child2Name,
    e.Child2Dob,
    e.Child3Name,
    e.Child3Dob,

    -- Lương & Phụ cấp
    e.GrossSalary,
    e.BasicSalary,
    e.HygieneAllowance,
    e.AttendanceAllowance,
    e.AbilityAllowance,
    e.PositionAllowance,
    e.FireProtectionAllowance,
    e.LivingAllowance,
    e.SkillAllowance,
    e.ChildCareAllowance,
    e.ProbationSalary85,
    e.PayWithin7Days,
    e.SalaryNote,
    e.SalaryIncreaseDate,

    -- Đánh giá tái ký & Luân chuyển bộ phận
    e.RenewalSignDate,
    e.RenewalEndDate,
    e.RenewalContractType,
    e.RenewalNoteVi,
    e.RenewalNoteEn,
    e.EvalAttitude,
    e.EvalPerformance,
    e.EvalSuitability,
    e.EvalCapability,
    e.EvalBehavior,
    e.EvalTotal,
    e.EvalGrade,
    e.EvalSequence,
    e.TransferDepartment,
    e.TransferReason,
    e.TransferDecisionNo,
    e.TransferDate,

    -- Chấm công / Bếp ăn / Kiểm tra tài khoản hệ thống từ SYS_Users
    e.UserGroup,
    e.MealDepartmentId,
    e.MealDepartmentCode,
    e.Status,
    e.UseFlag,
    u.Status AS AccountStatus,
    u.CreatedAt AS AccountCreatedAt
FROM dbo.HR_Employees e WITH (NOLOCK)
OUTER APPLY (
    SELECT TOP 1 u0.UserId, u0.Status, u0.CreatedAt
    FROM dbo.SYS_Users u0 WITH (NOLOCK)
    WHERE ISNULL(u0.UseFlag, 1) = 1
      AND u0.UserCode = e.UserCode
    ORDER BY u0.UserId DESC
) u
LEFT JOIN dbo.HR_Departments d WITH (NOLOCK) ON e.DepartmentId = d.DepartmentId
LEFT JOIN dbo.HR_PositionsRole p WITH (NOLOCK) ON e.PositionId = p.PositionId
LEFT JOIN dbo.HR_Employees m WITH (NOLOCK) ON e.ManagerUserCode = m.UserCode;
GO

-- Batch 3: Cập nhật Stored Procedure dbo.sp_CalculateTimesheetEngine ưu tiên HR_Employees.DepartmentType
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

        -- =========================================================================
        -- 0. NẠP CẤU HÌNH CA ĐỘNG TỪ dbo.HR_WorkShifts
        -- =========================================================================
        DECLARE @NowVn DATETIME = DATEADD(HOUR, 7, GETUTCDATE());
        DECLARE @OfficeDayShiftId INT = 1,    @OfficeDayStart TIME(7) = '07:30:00',   @OfficeDayEnd TIME(7) = '18:00:00',   @OfficeDayBreakStart TIME(7) = '12:06:00',   @OfficeDayGrace INT = 5,   @OfficeDayOvernight BIT = 0;
        DECLARE @OfficeNightShiftId INT = 2,  @OfficeNightStart TIME(7) = '20:00:00', @OfficeNightEnd TIME(7) = '05:36:00', @OfficeNightBreakStart TIME(7) = '00:00:00', @OfficeNightGrace INT = 5, @OfficeNightOvernight BIT = 1;
        DECLARE @ProdDayShiftId INT = NULL,   @ProdDayStart TIME(7) = '07:30:00',     @ProdDayEnd TIME(7) = '16:30:00',     @ProdDayBreakStart TIME(7) = '11:00:00',     @ProdDayGrace INT = 5,     @ProdDayOvernight BIT = 0,   @ProdDayEffectiveFrom DATE = '2026-12-11';
        DECLARE @ProdNightShiftId INT = NULL, @ProdNightStart TIME(7) = '20:00:00',   @ProdNightEnd TIME(7) = '04:00:00',   @ProdNightBreakStart TIME(7) = '23:30:00',   @ProdNightGrace INT = 5,   @ProdNightOvernight BIT = 1, @ProdNightEffectiveFrom DATE = '2026-12-11';

        SELECT TOP 1
            @OfficeDayShiftId   = ShiftId,
            @OfficeDayStart     = StartTime,
            @OfficeDayEnd       = EndTime,
            @OfficeDayBreakStart= ISNULL(BreakStartTime, '12:06:00'),
            @OfficeDayGrace     = ISNULL(GracePeriodMinutes, 5),
            @OfficeDayOvernight = ISNULL(IsOvernight, 0)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode IN ('SHIFT_OFFICE_DAY', 'SHIFT_DAY') AND UseFlag = 1
        ORDER BY CASE WHEN ShiftCode = 'SHIFT_OFFICE_DAY' THEN 0 ELSE 1 END;

        SELECT TOP 1
            @OfficeNightShiftId   = ShiftId,
            @OfficeNightStart     = StartTime,
            @OfficeNightEnd       = EndTime,
            @OfficeNightBreakStart= ISNULL(BreakStartTime, '00:00:00'),
            @OfficeNightGrace     = ISNULL(GracePeriodMinutes, 5),
            @OfficeNightOvernight = ISNULL(IsOvernight, 1)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode IN ('SHIFT_OFFICE_NIGHT', 'SHIFT_NIGHT') AND UseFlag = 1
        ORDER BY CASE WHEN ShiftCode = 'SHIFT_OFFICE_NIGHT' THEN 0 ELSE 1 END;

        SELECT TOP 1
            @ProdDayShiftId       = ShiftId,
            @ProdDayStart         = StartTime,
            @ProdDayEnd           = EndTime,
            @ProdDayBreakStart    = ISNULL(BreakStartTime, '11:00:00'),
            @ProdDayGrace         = ISNULL(GracePeriodMinutes, 5),
            @ProdDayOvernight     = ISNULL(IsOvernight, 0),
            @ProdDayEffectiveFrom = ISNULL(EffectiveFrom, '2026-12-11')
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode = 'SHIFT_PROD_DAY' AND UseFlag = 1;

        SELECT TOP 1
            @ProdNightShiftId       = ShiftId,
            @ProdNightStart         = StartTime,
            @ProdNightEnd           = EndTime,
            @ProdNightBreakStart    = ISNULL(BreakStartTime, '23:30:00'),
            @ProdNightGrace         = ISNULL(GracePeriodMinutes, 5),
            @ProdNightOvernight     = ISNULL(IsOvernight, 1),
            @ProdNightEffectiveFrom = ISNULL(EffectiveFrom, '2026-12-11')
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE ShiftCode = 'SHIFT_PROD_NIGHT' AND UseFlag = 1;

        -- =========================================================================
        -- 1. LỌC & KHỬ TRÙNG DỮ LIỆU THÔ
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
        LEFT JOIN dbo.SYS_DeviceSetup d WITH (NOLOCK) ON m.DeviceName = d.DeviceName OR m.DeviceId = d.BioStarDeviceId
        WHERE m.LogTimestamp >= DATEADD(DAY, -1, CAST(@FromDate AS DATETIME))
          AND m.LogTimestamp <  DATEADD(DAY,  2, CAST(@ToDate   AS DATETIME))
          AND ISNULL(m.UseFlag, 1) = 1
          AND m.EventDescription LIKE '%authentication succeeded%'
          AND m.EventDescription NOT LIKE '%failed%'
          AND m.EventDescription NOT LIKE '%update%'
          AND m.EventDescription NOT LIKE '%enrollment%'
          AND m.EventDescription NOT LIKE '%Door%'
          AND ISNULL(d.GateDirection, '') <> 'CANTEEN'
          AND m.DeviceName NOT LIKE '%CANTEEN%'
          AND (@UserCodeFilter IS NULL OR @UserCodeFilter = '' OR m.UserCode LIKE '%' + @UserCodeFilter + '%')
        GROUP BY LTRIM(RTRIM(m.UserCode)), m.LogTimestamp;

        CREATE CLUSTERED INDEX IX_RawPunches ON #RawPunches(CleanUserCode, LogTimestamp);

        -- =========================================================================
        -- 2. XÁC ĐỊNH KHỐI NHÂN VIÊN (IS_PRODUCTION: 1 = SẢN XUẤT, 0 = VĂN PHÒNG)
        --    Thứ tự ưu tiên:
        --      1) dbo.HR_Employees.DepartmentType (N'Sản xuất' vs N'Văn phòng')
        --      2) dbo.HR_Departments.Division ('PROD' vs 'OFFICE')
        --      3) Nhóm BioStar UserGroup / Thiết bị quẹt thẻ
        -- =========================================================================
        IF OBJECT_ID('tempdb..#EmpDivision') IS NOT NULL DROP TABLE #EmpDivision;

        ;WITH EmpDept AS (
            SELECT
                e.UserCode,
                MAX(CASE
                    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'SAN XUAT', N'PROD', N'PRODUCTION')
                        THEN 1
                    ELSE 0
                END) AS IsEmpProdType,
                MAX(CASE
                    WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'VAN PHONG', N'OFFICE')
                        THEN 1
                    ELSE 0
                END) AS IsEmpOfficeType,
                MAX(CASE WHEN UPPER(ISNULL(dept.Division, N'')) = N'PROD' THEN 1 ELSE 0 END) AS IsProdDept,
                MAX(CASE WHEN UPPER(ISNULL(dept.Division, N'')) = N'OFFICE' THEN 1 ELSE 0 END) AS IsOfficeDept
            FROM dbo.HR_Employees e WITH (NOLOCK)
            LEFT JOIN dbo.HR_Departments dept WITH (NOLOCK)
                ON e.DepartmentId = dept.DepartmentId
                OR (e.DepartmentId IS NULL AND e.DepartmentCode IS NOT NULL AND e.DepartmentCode = dept.DepartmentCode)
            WHERE ISNULL(e.UseFlag, 1) = 1
            GROUP BY e.UserCode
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
        )
        SELECT
            u.UserCode,
            ISNULL(u.FullName, u.UserCode) AS FullName,
            ISNULL(u.UserGroup, N'Chưa xếp nhóm') AS UserGroup,
            CASE
                WHEN ISNULL(ed.IsEmpProdType, 0) = 1 THEN 1
                WHEN ISNULL(ed.IsEmpOfficeType, 0) = 1 THEN 0
                WHEN ISNULL(ed.IsProdDept, 0) = 1 THEN 1
                WHEN ISNULL(ed.IsOfficeDept, 0) = 1 THEN 0
                WHEN UPPER(LTRIM(RTRIM(ISNULL(u.UserGroup, N'')))) IN (
                    '3IN1', 'PBA', 'LCM', 'QC', 'MATERIAL', 'WAREHOUSE',
                    'TECHNICAL PRODUCT', 'TECHNOLOGY PRODUCT', 'EHS',
                    'PART TIME', 'MI', 'AI', 'SMPS SMT', 'VB SMT',
                    'WIP', 'DSP', 'INTERN', 'OFFICE PRODUCT', 'PRODUCTION', 'PROD'
                ) THEN 1
                WHEN UPPER(LTRIM(RTRIM(ISNULL(u.UserGroup, N'')))) IN (
                    'HR', 'IT', 'ACC', 'PUR', 'PLANNING', 'EXIM',
                    'SALE', 'PRESIDENT', 'KOREAN', 'KOREAN HEVH',
                    'GA', 'BAO VE', 'VE SINH'
                ) THEN 0
                WHEN u.HasWorkshopPunch = 1 AND u.HasOfficePunch = 0 THEN 1
                ELSE 0
            END AS IsProduction
        INTO #EmpDivision
        FROM RawUsers u
        LEFT JOIN EmpDept ed ON u.UserCode = ed.UserCode;

        CREATE UNIQUE CLUSTERED INDEX IX_EmpDivision ON #EmpDivision(UserCode);

        -- =========================================================================
        -- 3. NHẬN DIỆN CA ĐÊM TRƯỚC (BAO GỒM @FromDate - 1) ĐỂ KHỬ LƯỢT TAN CA SÁNG HÔM SAU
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

        -- =========================================================================
        -- 4. LỌC LƯỢT QUẸT HỢP LỆ TRONG KỲ [@FromDate, @ToDate]
        -- =========================================================================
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

        -- =========================================================================
        -- 5. XÁC ĐỊNH CA LÀM (ƯU TIÊN HR_ShiftGroups), CHECK-IN & CHECK-OUT
        -- =========================================================================
        IF OBJECT_ID('tempdb..#ResolvedShifts') IS NOT NULL DROP TABLE #ResolvedShifts;

        ;WITH WorkDates AS (
            SELECT DISTINCT w.UserCode, w.EffectiveDate AS WorkDate
            FROM #WorkWindowPunches w
            WHERE w.EffectiveDate BETWEEN @FromDate AND @ToDate
            UNION
            SELECT n.UserCode, n.WorkDate
            FROM #NightShifts n
            WHERE n.WorkDate BETWEEN @FromDate AND @ToDate
        ),
        AssignedGroupShifts AS (
            SELECT
                m.UserCode,
                g.GroupName AS ShiftGroupName,
                g.ShiftId AS AssignedShiftId,
                g.EffectiveFrom AS GroupEffectiveFrom,
                g.EffectiveTo AS GroupEffectiveTo,
                m.AssignedDate,
                ws.IsOvernight AS AssignedIsOvernight
            FROM dbo.HR_ShiftGroupMembers m WITH (NOLOCK)
            INNER JOIN dbo.HR_ShiftGroups g WITH (NOLOCK) ON m.GroupId = g.GroupId
            INNER JOIN dbo.HR_WorkShifts ws WITH (NOLOCK) ON g.ShiftId = ws.ShiftId
            WHERE m.UseFlag = 1 AND g.UseFlag = 1 AND ws.UseFlag = 1
        ),
        DaySummary AS (
            SELECT
                wd.UserCode,
                wd.WorkDate,
                ed.FullName,
                COALESCE(ag.ShiftGroupName, ed.UserGroup) AS UserGroup,
                ed.IsProduction,
                ag.AssignedShiftId,
                ag.AssignedIsOvernight,
                ns.NightCheckIn,
                ns.NightCheckOut,

                MIN(CASE WHEN wp.IsGateIn = 1 AND CAST(wp.LogTimestamp AS DATE) = wd.WorkDate AND CAST(wp.LogTimestamp AS TIME(7)) BETWEEN '05:00:00' AND '14:30:00' THEN wp.LogTimestamp END) AS GateIn_Day,
                MIN(CASE WHEN wp.IsInternalDevice = 1 AND CAST(wp.LogTimestamp AS DATE) = wd.WorkDate AND CAST(wp.LogTimestamp AS TIME(7)) BETWEEN '05:30:00' AND '13:30:00' THEN wp.LogTimestamp END) AS InternalIn_Day,

                MAX(wp.LogTimestamp) AS LastPunchInDay,
                MIN(wp.LogTimestamp) AS FirstPunchInDay,
                MAX(CASE WHEN (wp.IsGateOut = 1 OR wp.IsInternalDevice = 1) AND CAST(wp.LogTimestamp AS DATE) = wd.WorkDate THEN wp.LogTimestamp END) AS DayOutCandidate
            FROM WorkDates wd
            JOIN #EmpDivision ed ON wd.UserCode = ed.UserCode
            LEFT JOIN AssignedGroupShifts ag
                ON wd.UserCode = ag.UserCode
               AND wd.WorkDate >= ag.GroupEffectiveFrom
               AND (ag.GroupEffectiveTo IS NULL OR wd.WorkDate <= ag.GroupEffectiveTo)
               AND wd.WorkDate >= ag.AssignedDate
            LEFT JOIN #NightShifts ns ON wd.UserCode = ns.UserCode AND wd.WorkDate = ns.WorkDate
            LEFT JOIN #WorkWindowPunches wp ON wd.UserCode = wp.UserCode AND wp.EffectiveDate = wd.WorkDate
            GROUP BY
                wd.UserCode, wd.WorkDate, ed.FullName, COALESCE(ag.ShiftGroupName, ed.UserGroup),
                ed.IsProduction, ag.AssignedShiftId, ag.AssignedIsOvernight, ns.NightCheckIn, ns.NightCheckOut
        ),
        NormalizedDayCheckIn AS (
            SELECT
                ds.*,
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
        )
        SELECT
            nd.UserCode,
            nd.FullName,
            nd.UserGroup,
            nd.WorkDate,
            CASE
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
                ELSE 0
            END AS ShiftId,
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
        -- 6. TÍNH LATE MINUTES, EARLY MINUTES, WORK UNITS, OT HOURS & TRẠNG THÁI
        -- =========================================================================
        IF OBJECT_ID('tempdb..#ShiftConfigs') IS NOT NULL DROP TABLE #ShiftConfigs;

        CREATE TABLE #ShiftConfigs (
            ShiftId INT PRIMARY KEY,
            PolicyId INT NULL,
            StartTime TIME(7) NOT NULL,
            EndTime TIME(7) NOT NULL,
            BreakStartTime TIME(7) NULL,
            GracePeriodMinutes INT NOT NULL,
            IsOvernight BIT NOT NULL
        );

        INSERT INTO #ShiftConfigs (ShiftId, PolicyId, StartTime, EndTime, BreakStartTime, GracePeriodMinutes, IsOvernight)
        SELECT
            ShiftId,
            PolicyId,
            StartTime,
            EndTime,
            BreakStartTime,
            ISNULL(GracePeriodMinutes, 5),
            ISNULL(IsOvernight, 0)
        FROM dbo.HR_WorkShifts WITH (NOLOCK)
        WHERE UseFlag = 1;

        IF NOT EXISTS (SELECT 1 FROM #ShiftConfigs WHERE ShiftId = @OfficeDayShiftId)
            INSERT INTO #ShiftConfigs VALUES (@OfficeDayShiftId, NULL, @OfficeDayStart, @OfficeDayEnd, @OfficeDayBreakStart, @OfficeDayGrace, @OfficeDayOvernight);
        IF NOT EXISTS (SELECT 1 FROM #ShiftConfigs WHERE ShiftId = @OfficeNightShiftId)
            INSERT INTO #ShiftConfigs VALUES (@OfficeNightShiftId, NULL, @OfficeNightStart, @OfficeNightEnd, @OfficeNightBreakStart, @OfficeNightGrace, @OfficeNightOvernight);

        IF OBJECT_ID('tempdb..#CalculatedPrep') IS NOT NULL DROP TABLE #CalculatedPrep;

        ;WITH Anchors AS (
            SELECT
                r.UserCode,
                r.FullName,
                r.UserGroup,
                r.WorkDate,
                r.ShiftId,
                sc.PolicyId,
                r.CheckInTime,
                r.CheckOutTime,
                sc.GracePeriodMinutes,
                sc.IsOvernight,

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
                END AS ZeroUnitCutoff
            FROM #ResolvedShifts r
            LEFT JOIN #ShiftConfigs sc ON r.ShiftId = sc.ShiftId
        ),
        EnrichedRaw AS (
            SELECT
                a.*,
                COALESCE(
                    (
                        SELECT TOP 1 UPPER(LTRIM(RTRIM(hc.DayType)))
                        FROM dbo.HR_WorkCalendar hc WITH (NOLOCK)
                        WHERE hc.UseFlag = 1
                          AND hc.CalendarDate = a.WorkDate
                          AND a.PolicyId IS NOT NULL
                          AND hc.PolicyId = a.PolicyId
                    ),
                    (
                        SELECT TOP 1 UPPER(LTRIM(RTRIM(hc.DayType)))
                        FROM dbo.HR_WorkCalendar hc WITH (NOLOCK)
                        WHERE hc.UseFlag = 1
                          AND hc.CalendarDate = a.WorkDate
                          AND hc.PolicyId IS NULL
                    ),
                    CASE
                        WHEN EXISTS (
                            SELECT 1
                            FROM dbo.HR_WorkCalendar comp WITH (NOLOCK)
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
                            WHERE wp.PolicyId = a.PolicyId
                              AND CHARINDEX(
                                  CASE ((DATEDIFF(DAY, '19000101', a.WorkDate) % 7) + 1)
                                      WHEN 1 THEN 'MON'
                                      WHEN 2 THEN 'TUE'
                                      WHEN 3 THEN 'WED'
                                      WHEN 4 THEN 'THU'
                                      WHEN 5 THEN 'FRI'
                                      WHEN 6 THEN 'SAT'
                                      ELSE 'SUN'
                                  END,
                                  UPPER(ISNULL(wp.WeekendDays, 'SAT,SUN'))
                              ) > 0
                        ) THEN 'WEEKEND'
                        ELSE 'WEEKDAY'
                    END
                ) AS CalendarDayType,

                CASE
                    WHEN EXISTS (
                        SELECT 1
                        FROM dbo.HR_WorkCalendar curHc WITH (NOLOCK)
                        INNER JOIN dbo.HR_WorkCalendar origHol WITH (NOLOCK)
                            ON origHol.UseFlag = 1
                           AND origHol.CalendarDate = curHc.CompensatedDate
                           AND UPPER(LTRIM(RTRIM(origHol.DayType))) = 'HOLIDAY'
                           AND (origHol.PolicyId IS NULL OR origHol.PolicyId = a.PolicyId)
                        WHERE curHc.UseFlag = 1
                          AND curHc.CalendarDate = a.WorkDate
                          AND UPPER(LTRIM(RTRIM(curHc.DayType))) = 'COMPENSATORY_OFF'
                          AND (curHc.PolicyId IS NULL OR curHc.PolicyId = a.PolicyId)
                    ) THEN 1 ELSE 0
                END AS IsHolidayCompOff
            FROM Anchors a
        ),
        Enriched AS (
            SELECT
                er.*,
                CASE
                    WHEN er.CalendarDayType = 'COMPENSATED_WORKDAY' THEN 'WEEKDAY'
                    WHEN er.CalendarDayType IN ('COMPENSATORY_OFF', 'COMPANY_OFF') THEN 'WEEKEND'
                    ELSE er.CalendarDayType
                END AS DayType,

                CASE
                    WHEN er.ShiftEndTimestamp IS NULL THEN NULL
                    WHEN er.ShiftId = @OfficeNightShiftId THEN DATEADD(MINUTE, -36, er.ShiftEndTimestamp)
                    ELSE DATEADD(MINUTE, -30, er.ShiftEndTimestamp)
                END AS EarlyLeaveCutoff,

                CASE
                    WHEN er.CheckInTime IS NOT NULL AND er.ShiftStartTimestamp IS NOT NULL
                         AND DATEDIFF(MINUTE, er.ShiftStartTimestamp, er.CheckInTime) > er.GracePeriodMinutes
                    THEN DATEDIFF(MINUTE, er.ShiftStartTimestamp, er.CheckInTime)
                    ELSE 0
                END AS LateMinutes,

                CASE
                    WHEN er.CheckOutTime IS NOT NULL AND er.ShiftEndTimestamp IS NOT NULL
                         AND er.CheckOutTime < er.ShiftEndTimestamp
                         AND DATEDIFF(MINUTE, er.CheckOutTime, er.ShiftEndTimestamp) > 0
                    THEN DATEDIFF(MINUTE, er.CheckOutTime, er.ShiftEndTimestamp)
                    ELSE 0
                END AS EarlyMinutes,

                CASE
                    WHEN er.CheckInTime IS NOT NULL AND er.CheckOutTime IS NOT NULL AND er.ShiftEndTimestamp IS NOT NULL
                    THEN DATEDIFF(MINUTE, er.ShiftEndTimestamp, er.CheckOutTime)
                    ELSE 0
                END AS OvertimeMinutesAfterShift,

                CASE
                    WHEN er.ShiftId > 0 AND er.CheckInTime IS NOT NULL AND er.CheckOutTime IS NULL AND @NowVn < er.ShiftEndTimestamp
                    THEN 1 ELSE 0
                END AS IsShiftInProgress
            FROM EnrichedRaw er
        )
        SELECT
            e.*,
            CASE
                WHEN e.ShiftId = 0 OR (e.CheckInTime IS NULL AND e.CheckOutTime IS NULL) THEN 0.0
                WHEN e.IsShiftInProgress = 1 THEN 0.0
                WHEN e.CalendarDayType IN ('HOLIDAY', 'COMPANY_OFF') THEN 1.0
                WHEN e.CalendarDayType = 'COMPENSATORY_OFF' AND e.IsHolidayCompOff = 1 THEN 1.0
                WHEN e.CalendarDayType = 'COMPENSATED_WORKDAY' THEN
                    CASE
                        WHEN e.CheckInTime IS NULL OR e.CheckOutTime IS NULL THEN 0.5
                        WHEN (e.ZeroUnitCutoff IS NOT NULL AND e.CheckOutTime < e.ZeroUnitCutoff) OR e.TotalStayMinutes < 240 THEN 0.0
                        WHEN e.EarlyLeaveCutoff IS NOT NULL AND e.CheckOutTime < e.EarlyLeaveCutoff THEN 0.5
                        ELSE 1.0
                    END
                WHEN e.DayType = 'WEEKEND' THEN 0.0
                WHEN e.CheckInTime IS NULL OR e.CheckOutTime IS NULL THEN 0.5
                WHEN (e.ZeroUnitCutoff IS NOT NULL AND e.CheckOutTime < e.ZeroUnitCutoff) OR e.TotalStayMinutes < 240 THEN 0.0
                WHEN e.EarlyLeaveCutoff IS NOT NULL AND e.CheckOutTime < e.EarlyLeaveCutoff THEN 0.5
                ELSE 1.0
            END AS WorkUnits,

            CASE
                WHEN e.ShiftId > 0 AND e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL AND e.DayType IN ('WEEKEND', 'HOLIDAY') AND e.TotalStayMinutes >= 30
                THEN CAST(ROUND((FLOOR(e.TotalStayMinutes / 10.0) * 10.0) / 60.0, 1) AS DECIMAL(4,1))
                WHEN e.ShiftId > 0 AND e.CheckInTime IS NOT NULL AND e.CheckOutTime IS NOT NULL AND e.OvertimeMinutesAfterShift >= 30
                THEN CAST(ROUND((FLOOR(e.OvertimeMinutesAfterShift / 10.0) * 10.0) / 60.0, 1) AS DECIMAL(4,1))
                ELSE 0.0
            END AS OtHours
        INTO #CalculatedPrep
        FROM Enriched e;

        IF OBJECT_ID('tempdb..#CalculatedResults') IS NOT NULL DROP TABLE #CalculatedResults;

        SELECT
            c.UserCode,
            c.FullName,
            c.UserGroup,
            c.WorkDate,
            CASE WHEN c.ShiftId = 0 THEN @OfficeDayShiftId ELSE c.ShiftId END AS ShiftId,
            c.PolicyId,
            c.DayType,
            c.ShiftEndTimestamp,
            c.CheckInTime,
            c.CheckOutTime,
            c.LateMinutes,
            c.EarlyMinutes,
            c.WorkUnits,
            c.OtHours,

            CASE
                WHEN c.IsShiftInProgress = 1 THEN CASE WHEN c.LateMinutes > 0 THEN 1 ELSE 0 END
                WHEN c.ShiftId = 0
                  OR c.CheckInTime IS NULL
                  OR c.CheckOutTime IS NULL
                  OR (c.DayType = 'WEEKDAY' AND c.WorkUnits < 1.0)
                  OR (c.DayType = 'WEEKDAY' AND c.LateMinutes > 0)
                THEN 1 ELSE 0
            END AS IsWarning,

            CASE
                WHEN c.IsShiftInProgress = 1 THEN
                    CASE
                        WHEN c.LateMinutes > 0
                            THEN N'Đang trong ca - Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N' phút (' + CONVERT(VARCHAR(8), c.CheckInTime, 108) + N')'
                        ELSE N'Đã chấm công vào ca - Chờ quẹt ra cuối ngày'
                    END
                WHEN c.ShiftId = 0 THEN N'Không xác định được ca làm việc (Quẹt ngoài khung giờ) - Cần HR sửa tay'
                WHEN c.CheckInTime IS NULL AND c.CheckOutTime IS NULL THEN N'Không có dữ liệu quẹt thẻ trong ngày'
                WHEN c.CheckInTime IS NULL THEN N'Thiếu quẹt thẻ đầu ca (Missed Check-In) - Cần HR duyệt'
                WHEN c.CheckOutTime IS NULL THEN N'Thiếu quẹt thẻ lúc về (Missed Check-Out) - Cần HR duyệt'
                WHEN c.CalendarDayType = 'COMPENSATED_WORKDAY' THEN
                    CASE
                        WHEN c.LateMinutes > 0 THEN N'Đi làm T7/CN hoán đổi ngày nghỉ bù - Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N'p (1.0 công chuẩn)'
                        ELSE N'Đi làm T7/CN hoán đổi ngày nghỉ bù - Tính công chuẩn'
                    END
                WHEN c.DayType IN ('WEEKEND', 'HOLIDAY') THEN N'Đi làm ngày ' +
                    CASE
                        WHEN c.CalendarDayType = 'HOLIDAY' THEN N'Lễ'
                        WHEN c.CalendarDayType = 'COMPENSATORY_OFF' THEN N'Nghỉ bù'
                        WHEN c.CalendarDayType = 'COMPANY_OFF' THEN N'Nghỉ công ty'
                        ELSE N'Cuối tuần'
                    END + N' - Tính tăng ca OT'
                WHEN c.WorkUnits = 0.0
                    THEN N'Về sớm trước giờ ăn cơm hoặc ở dưới 4 tiếng (' + CONVERT(VARCHAR(8), c.CheckOutTime, 108) + N') - Tính 0 công'
                WHEN c.WorkUnits = 0.5
                    THEN N'Về sớm ' + CASE WHEN c.IsOvernight = 1 THEN N'ca đêm ' ELSE N'ca ngày ' END
                         + N'(' + CONVERT(VARCHAR(8), c.CheckOutTime, 108) + N', sớm ' + CAST(c.EarlyMinutes AS NVARCHAR(10)) + N'p) - Tính 0.5 công'
                WHEN c.LateMinutes > 0
                    THEN N'Đi trễ ' + CAST(c.LateMinutes AS NVARCHAR(10)) + N' phút (' + CONVERT(VARCHAR(8), c.CheckInTime, 108) + N')'
                ELSE N'Khớp ca chuẩn xác'
            END AS WarningReason,

            CASE
                WHEN c.IsShiftInProgress = 1 THEN
                    CASE WHEN c.LateMinutes > 0 THEN N'LATE' ELSE N'PRESENT' END
                WHEN c.ShiftId = 0 OR c.CheckInTime IS NULL OR c.CheckOutTime IS NULL OR (c.DayType = 'WEEKDAY' AND c.WorkUnits = 0.0)
                    THEN N'Pending_Review'
                WHEN c.DayType IN ('WEEKEND', 'HOLIDAY') THEN N'OT_' + c.DayType
                WHEN c.WorkUnits = 0.5 THEN N'EARLY'
                WHEN c.LateMinutes > 0 THEN N'LATE'
                ELSE N'PUNCTUAL'
            END AS Status
        INTO #CalculatedResults
        FROM #CalculatedPrep c;

        -- =========================================================================
        -- 7. MERGE NGUYÊN TỬ VÀO BẢNG dbo.HR_WorkSummary (CÓ LOG QUẸT THẺ)
        -- =========================================================================
        MERGE INTO dbo.HR_WorkSummary AS target
        USING (
            SELECT 
                r.*, 
                u.UserId 
            FROM (
                SELECT *, ROW_NUMBER() OVER (PARTITION BY UserCode, WorkDate ORDER BY WorkUnits DESC, OtHours DESC, CheckInTime ASC) AS rn
                FROM #CalculatedResults
            ) r
            LEFT JOIN (
                SELECT UserCode, MAX(UserId) AS UserId 
                FROM dbo.SYS_Users WITH (NOLOCK) 
                GROUP BY UserCode
            ) u ON r.UserCode = u.UserCode
            WHERE r.rn = 1
        ) AS source
        ON (target.UserCode = source.UserCode AND target.WorkDate = source.WorkDate)
        
        WHEN MATCHED THEN
            UPDATE SET 
                target.UserId        = source.UserId,
                target.FullName      = ISNULL(source.FullName, target.FullName),
                target.UserGroup     = ISNULL(source.UserGroup, target.UserGroup),
                target.ShiftId       = source.ShiftId,
                target.CheckInTime   = source.CheckInTime,
                target.CheckOutTime  = source.CheckOutTime,
                target.LateMinutes   = source.LateMinutes,
                target.EarlyMinutes  = source.EarlyMinutes,
                target.WorkUnits     = source.WorkUnits,
                target.OtHours       = source.OtHours,
                target.Status        = source.Status,
                target.Comment       = source.WarningReason,
                target.IsWarning     = source.IsWarning,
                target.WarningReason = source.WarningReason,
                target.CreatedAt     = GETUTCDATE()

        WHEN NOT MATCHED THEN
            INSERT (
                UserId, UserCode, FullName, UserGroup, WorkDate, ShiftId,
                CheckInTime, CheckOutTime, LateMinutes, EarlyMinutes, 
                WorkUnits, OtHours, Status, Comment, IsWarning, WarningReason, CreatedAt
            )
            VALUES (
                source.UserId, source.UserCode, source.FullName, source.UserGroup, source.WorkDate, source.ShiftId,
                source.CheckInTime, source.CheckOutTime, source.LateMinutes, source.EarlyMinutes, 
                source.WorkUnits, source.OtHours, source.Status, source.WarningReason, 
                source.IsWarning, source.WarningReason, GETUTCDATE()
            );

        -- =========================================================================
        -- 7B. XỬ LÝ CÔNG CHO NGÀY NGHỈ LỄ, NGHỈ CÔNG TY & NGHỈ BÙ KHI KHÔNG QUẸT THẺ
        -- =========================================================================
        IF OBJECT_ID(N'dbo.HR_WorkCalendar', N'U') IS NOT NULL
        BEGIN
            ;WITH ActiveEmployees AS (
                SELECT
                    LTRIM(RTRIM(e.UserCode)) AS UserCode,
                    MAX(e.FullName) AS FullName,
                    MAX(ISNULL(d.DepartmentName, e.UserGroup)) AS UserGroup,
                    MAX(CASE
                        WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'SAN XUAT', N'PROD', N'PRODUCTION')
                            THEN 2
                        WHEN UPPER(LTRIM(RTRIM(ISNULL(e.DepartmentType, N'')))) COLLATE Latin1_General_CI_AI IN (N'VAN PHONG', N'OFFICE')
                            THEN 1
                        WHEN UPPER(ISNULL(d.Division, N'')) = N'PROD'
                            THEN 2
                        ELSE 1
                    END) AS PolicyId,
                    MAX(u.UserId) AS UserId
                FROM dbo.HR_Employees e WITH (NOLOCK)
                LEFT JOIN dbo.HR_Departments d WITH (NOLOCK)
                    ON e.DepartmentId = d.DepartmentId
                    OR (e.DepartmentId IS NULL AND e.DepartmentCode = d.DepartmentCode)
                LEFT JOIN dbo.SYS_Users u WITH (NOLOCK) ON LTRIM(RTRIM(u.UserCode)) = LTRIM(RTRIM(e.UserCode))
                WHERE ISNULL(e.UseFlag, 1) = 1
                  AND LTRIM(RTRIM(ISNULL(e.UserCode, ''))) <> ''
                  AND (@UserCodeFilter IS NULL OR @UserCodeFilter = '' OR e.UserCode LIKE '%' + @UserCodeFilter + '%')
                GROUP BY LTRIM(RTRIM(e.UserCode))
            ),
            CalendarLeavesInRange AS (
                SELECT
                    ae.UserCode,
                    ae.FullName,
                    ae.UserGroup,
                    ae.UserId,
                    hc.CalendarDate AS WorkDate,
                    CASE WHEN ae.PolicyId = 2 AND @ProdDayShiftId IS NOT NULL THEN @ProdDayShiftId ELSE @OfficeDayShiftId END AS DefaultShiftId,
                    UPPER(LTRIM(RTRIM(hc.DayType))) AS DayType,
                    CASE
                        WHEN UPPER(LTRIM(RTRIM(hc.DayType))) IN ('HOLIDAY', 'COMPANY_OFF') THEN 1.0
                        WHEN UPPER(LTRIM(RTRIM(hc.DayType))) = 'COMPENSATORY_OFF' AND EXISTS (
                            SELECT 1 FROM dbo.HR_WorkCalendar orig WITH (NOLOCK)
                            WHERE orig.UseFlag = 1
                              AND orig.CalendarDate = hc.CompensatedDate
                              AND UPPER(LTRIM(RTRIM(orig.DayType))) = 'HOLIDAY'
                              AND (orig.PolicyId IS NULL OR orig.PolicyId = ae.PolicyId)
                        ) THEN 1.0
                        ELSE 0.0
                    END AS TargetWorkUnits,
                    ISNULL(
                        NULLIF(LTRIM(RTRIM(hc.HolidayName)), N''),
                        CASE UPPER(LTRIM(RTRIM(hc.DayType)))
                            WHEN 'HOLIDAY' THEN N'Nghỉ Lễ hưởng nguyên lương'
                            WHEN 'COMPENSATORY_OFF' THEN
                                CASE
                                    WHEN hc.CompensatedDate IS NOT NULL
                                    THEN N'Nghỉ bù cho ngày ' + CONVERT(VARCHAR(10), hc.CompensatedDate, 103) + N' (coi như nghỉ cuối tuần)'
                                    ELSE N'Nghỉ bù (coi như nghỉ cuối tuần)'
                                END
                            ELSE N'Nghỉ công ty hưởng lương'
                        END
                    ) AS HolidayLabel,
                    ROW_NUMBER() OVER (PARTITION BY ae.UserCode, hc.CalendarDate ORDER BY CASE WHEN hc.PolicyId IS NOT NULL THEN 0 ELSE 1 END, hc.CalendarId DESC) AS rn
                FROM ActiveEmployees ae
                INNER JOIN dbo.HR_WorkCalendar hc WITH (NOLOCK)
                    ON hc.UseFlag = 1
                   AND hc.CalendarDate BETWEEN @FromDate AND @ToDate
                   AND hc.CalendarDate <= CAST(@NowVn AS DATE)
                   AND UPPER(LTRIM(RTRIM(hc.DayType))) IN ('HOLIDAY', 'COMPENSATORY_OFF', 'COMPANY_OFF')
                   AND (hc.PolicyId IS NULL OR hc.PolicyId = ae.PolicyId)
                WHERE NOT EXISTS (
                    SELECT 1 FROM #CalculatedResults cr
                    WHERE cr.UserCode = ae.UserCode AND cr.WorkDate = hc.CalendarDate
                )
                  AND NOT (
                    UPPER(LTRIM(RTRIM(hc.DayType))) = 'HOLIDAY'
                    AND EXISTS (
                        SELECT 1 FROM dbo.HR_WorkCalendar comp WITH (NOLOCK)
                        WHERE comp.UseFlag = 1
                          AND UPPER(LTRIM(RTRIM(comp.DayType))) = 'COMPENSATORY_OFF'
                          AND comp.CompensatedDate = hc.CalendarDate
                          AND (comp.PolicyId IS NULL OR comp.PolicyId = ae.PolicyId)
                    )
                  )
            )
            MERGE INTO dbo.HR_WorkSummary AS target
            USING (SELECT * FROM CalendarLeavesInRange WHERE rn = 1) AS source
            ON (target.UserCode = source.UserCode AND target.WorkDate = source.WorkDate)
            WHEN NOT MATCHED THEN
                INSERT (
                    UserId, UserCode, FullName, UserGroup, WorkDate, ShiftId,
                    CheckInTime, CheckOutTime, LateMinutes, EarlyMinutes,
                    WorkUnits, OtHours, Status, Comment, IsWarning, WarningReason, CreatedAt
                )
                VALUES (
                    source.UserId, source.UserCode, source.FullName, source.UserGroup, source.WorkDate, source.DefaultShiftId,
                    NULL, NULL, 0, 0,
                    source.TargetWorkUnits, 0.0, source.DayType, source.HolidayLabel, 0, source.HolidayLabel, GETUTCDATE()
                );
        END

        -- =========================================================================
        -- 8. TÁCH CHI TIẾT GIỜ OT THEO TỪNG MỨC HỆ SỐ % VÀO HR_WorkSummaryOtDetails
        -- =========================================================================
        IF OBJECT_ID(N'dbo.HR_WorkSummaryOtDetails', N'U') IS NOT NULL
           AND OBJECT_ID(N'dbo.HR_OtRateRules', N'U') IS NOT NULL
        BEGIN
            DELETE FROM dbo.HR_WorkSummaryOtDetails
            WHERE WorkDate BETWEEN @FromDate AND @ToDate
              AND (@UserCodeFilter IS NULL OR @UserCodeFilter = '' OR UserCode LIKE '%' + @UserCodeFilter + '%');

            ;WITH OtWindows AS (
                SELECT
                    cr.UserCode,
                    cr.WorkDate,
                    cr.ShiftId,
                    cr.PolicyId,
                    cr.DayType,
                    CASE WHEN cr.DayType IN ('WEEKEND', 'HOLIDAY') THEN cr.CheckInTime ELSE cr.ShiftEndTimestamp END AS OtWinStart,
                    cr.CheckOutTime AS OtWinEnd
                FROM #CalculatedResults cr
                WHERE cr.OtHours > 0
                  AND cr.CheckInTime IS NOT NULL
                  AND cr.CheckOutTime IS NOT NULL
                  AND (cr.DayType IN ('WEEKEND', 'HOLIDAY') OR cr.ShiftEndTimestamp IS NOT NULL)
            ),
            RuleMatches AS (
                SELECT
                    ow.UserCode,
                    ow.WorkDate,
                    ow.ShiftId,
                    ow.DayType,
                    rr.RuleId,
                    rr.OtTypeCode,
                    rr.OtRatePercent,
                    DATEDIFF(
                        MINUTE,
                        CASE WHEN ow.OtWinStart > rw.RuleStart THEN ow.OtWinStart ELSE rw.RuleStart END,
                        CASE WHEN ow.OtWinEnd   < rw.RuleEnd   THEN ow.OtWinEnd   ELSE rw.RuleEnd   END
                    ) AS OverlapMinutes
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
            )
            INSERT INTO dbo.HR_WorkSummaryOtDetails (UserCode, WorkDate, ShiftId, DayType, OtTypeCode, OtRatePercent, OtHours, RuleId)
            SELECT
                rm.UserCode,
                rm.WorkDate,
                rm.ShiftId,
                rm.DayType,
                rm.OtTypeCode,
                rm.OtRatePercent,
                CAST(ROUND((FLOOR(SUM(rm.OverlapMinutes) / 10.0) * 10.0) / 60.0, 2) AS DECIMAL(5,2)) AS OtHours,
                MIN(rm.RuleId) AS RuleId
            FROM RuleMatches rm
            WHERE rm.OverlapMinutes >= 10
            GROUP BY rm.UserCode, rm.WorkDate, rm.ShiftId, rm.DayType, rm.OtTypeCode, rm.OtRatePercent
            HAVING FLOOR(SUM(rm.OverlapMinutes) / 10.0) > 0;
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

GO
-- [PHẦN 4/4] SẮP XẾP LẠI THỨ TỰ MENU PHÂN HỆ HR
-- ==========================================================================================
-- Migration: V20261201_07__Reorder_HR_ProgramMenus.sql
-- Purpose:
--   Sắp xếp lại SortOrder của 13 màn hình con thuộc phân hệ 2000_HR theo đúng 4 bước nghiệp vụ:
--     Bước 1 - HR Hồ sơ:        Phòng ban -> Hồ sơ Nhân viên -> Hợp đồng
--     Bước 2 - HR Chấm công:    Ca làm việc -> Phân ca -> Lịch làm việc (Lịch nghỉ) -> Máy chấm công
--     Bước 3 - HR Phép & OT:    Cấu hình Nghỉ phép -> Quản lý & Duyệt nghỉ phép -> Quản lý & Duyệt tăng ca
--     Bước 4 - HR Lương & BH:   Tổng hợp Giờ công -> Báo cáo Giờ công -> Quản lý Bảng lương
-- Tuyệt đối KHÔNG TRUNCATE hay thay đổi ProgramId / ProgramKey (tuân thủ AGENTS.md).
-- ==========================================================================================

SET NOCOUNT ON;
GO

UPDATE dbo.SYS_ProgramMenus
SET SortOrder = CASE ProgramKey
    -- Bước 1: HR Hồ sơ
    WHEN '2001_HR_DEPT'              THEN 2001
    WHEN '2011_HR_EMPLOYEES'         THEN 2002
    WHEN '2002_HR_CONT'              THEN 2003
    -- Bước 2: HR Chấm công
    WHEN '2005_HR_SHIFT_SETUP'       THEN 2004
    WHEN '2012_HR_SHIFT_GROUPS'      THEN 2005
    WHEN '2013_HR_WORK_CALENDAR'     THEN 2006
    WHEN '2007_HR_MACHINE_RECORDS'   THEN 2007
    -- Bước 3: HR Phép & Tăng ca
    WHEN '2003_HR_LEAV'              THEN 2008
    WHEN '2008_HR_TIMEOFF_REQUESTS'  THEN 2009
    WHEN '2009_HR_OT_REGISTRATION'   THEN 2010
    -- Bước 4: HR Lương & Bảo hiểm
    WHEN '2006_HR_WORK_SUMMARY'      THEN 2011
    WHEN '2010_HR_WORK_TIME_REPORT'  THEN 2012
    WHEN '2004_HR_PAYROLL'           THEN 2013
    ELSE SortOrder
END,
UpdatedAt = GETDATE(),
UpdatedBy = 'SYSTEM'
WHERE ParentProgramKey = '2000_HR'
  AND ProgramKey IN (
    '2001_HR_DEPT',
    '2011_HR_EMPLOYEES',
    '2002_HR_CONT',
    '2005_HR_SHIFT_SETUP',
    '2012_HR_SHIFT_GROUPS',
    '2013_HR_WORK_CALENDAR',
    '2007_HR_MACHINE_RECORDS',
    '2003_HR_LEAV',
    '2008_HR_TIMEOFF_REQUESTS',
    '2009_HR_OT_REGISTRATION',
    '2006_HR_WORK_SUMMARY',
    '2010_HR_WORK_TIME_REPORT',
    '2004_HR_PAYROLL'
  );
GO

GO
PRINT N'=== HOÀN TẤT DEPLOYMENT DB_REAL (2026-12-01) ===';
GO
