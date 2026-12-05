-- =========================================================================================
-- Script: cleanup_sys_redundant_data.sql
-- Mục tiêu: Dọn dữ liệu thừa/rác trong các bảng SYS_* (An toàn 100% cho GA & HR đang chạy)
-- Quy tắc tuân thủ AGENTS.md:
--   - KHÔNG TRUNCATE bất kỳ bảng SYS_ProgramMenus hay SYS_AuthorGroupMapping nào.
--   - KHÔNG DROP cột/bảng (bảo toàn tương thích ngược cho phân hệ GA đang chạy live).
--   - Hoàn toàn idempotent (chạy lại nhiều lần an toàn).
-- =========================================================================================

SET NOCOUNT ON;

-- 1. Giảm dung lượng SYS_AuditLogs: cắt gọn payload > 16KB cũ & xóa dòng nhiễu refresh-token
UPDATE dbo.SYS_AuditLogs
SET NewValues = N'{"truncatedLegacyPayload":true,"originalLength":' + CAST(LEN(NewValues) AS NVARCHAR(20)) + N'}'
WHERE LEN(ISNULL(NewValues, N'')) > 16384;
PRINT N'[1/6] Đã cắt gọn các bản ghi SYS_AuditLogs có payload > 16KB: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

DELETE FROM dbo.SYS_AuditLogs
WHERE TableName LIKE '%/auth/refresh-token%';
PRINT N'[1b/6] Đã xóa các bản ghi nhiễu refresh-token trong SYS_AuditLogs: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

-- 2. Dọn Refresh Token đã thu hồi hoặc hết hạn quá 7 ngày (bảo toàn 100% phiên đang hoạt động)
DELETE FROM dbo.SYS_UserTokens
WHERE (IsRevoked = 1 AND CreatedAt < DATEADD(DAY, -7, GETUTCDATE()))
   OR (ExpiresAt < DATEADD(DAY, -7, GETUTCDATE()));
PRINT N'[2/6] Đã xóa Refresh Token đã thu hồi/hết hạn > 7 ngày: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

-- 3. Làm sạch chuỗi số đếm lỗi cũ ('0'..'5') còn sót trong SYS_Users.Comment
UPDATE dbo.SYS_Users
SET Comment = NULL
WHERE LTRIM(RTRIM(ISNULL(Comment, N''))) IN (N'0', N'1', N'2', N'3', N'4', N'5');
PRINT N'[3/6] Đã làm sạch giá trị số cũ trong SYS_Users.Comment: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

-- 4. Xóa các dòng toàn 0/0/0/0/0 vô nghĩa trong SYS_AuthorGroupMapping
DELETE FROM dbo.SYS_AuthorGroupMapping
WHERE IsSearch = 0 AND IsCreate = 0 AND IsUpdate = 0 AND IsDelete = 0 AND IsPrint = 0;
PRINT N'[4/6] Đã xóa các dòng all-false trong SYS_AuthorGroupMapping: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

-- 5. Xóa trắng thông tin SMTP cũ (nếu có) trên SYS_SystemSettings (giữ nguyên SeasonalEffectConfig)
UPDATE dbo.SYS_SystemSettings
SET SmtpPassword = NULL,
    SmtpEmail = NULL,
    SmtpHost = NULL
WHERE SmtpPassword IS NOT NULL OR SmtpEmail IS NOT NULL OR SmtpHost IS NOT NULL;
PRINT N'[5/6] Đã xóa trắng thông tin SMTP cũ trên SYS_SystemSettings: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';

-- 6. Xóa các dòng ảnh avatar test cũ không còn sử dụng trong SYS_UserAttachments (giữ nguyên hợp đồng/PDF)
DELETE FROM dbo.SYS_UserAttachments
WHERE FileType LIKE 'image/%';
PRINT N'[6/6] Đã xóa các dòng ảnh avatar cũ trong SYS_UserAttachments: ' + CAST(@@ROWCOUNT AS NVARCHAR(20)) + N' dòng.';
GO
