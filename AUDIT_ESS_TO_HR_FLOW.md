# BÁO CÁO KIỂM TOÁN TOÀN DIỆN LUỒNG NGHIỆP VỤ ESS-HR → HR (`AUDIT_ESS_TO_HR_FLOW`)

- **Ngày kiểm toán:** 26/12/2026
- **Vai trò thực hiện:** Senior System Architect & QA Lead
- **Phạm vi kiểm toán:** Toàn bộ luồng dữ liệu, phân quyền, API, Stored Procedures và giao diện từ **ESS / ESS_DEPT_HR → HR** trên 3 tầng:
  - `HRM.Frontend` (React 18 / Ant Design v5.29 / UmiJS / ProComponents — 172 file thuộc ESS-HR, HR và component dùng chung; loại trừ tuyệt đối phân hệ GA).
  - `HRM.Backend` (.NET 8 / Dapper SQL — Domains `ESS`, `HR`, `SYS` dùng chung, Middleware & Helpers).
  - SQL Server (`HRM_TEST_DB` — đối chiếu trực tiếp bảng RBAC, dữ liệu thực tế, `VW_HR_Employees`, `VW_HR_TimesheetCalc`, `sp_CalculateTimesheetEngine` và 5 SP con `sp_TS_01..05`).
- **Nguyên tắc tuân thủ:**
  - **Mục 1–7 (Logic nghiệp vụ, API, Database):** Kiểm toán **CHỈ ĐỌC (Read-Only)** — không chỉnh sửa mã nguồn Backend, không sửa logic nghiệp vụ Frontend, không thay đổi dữ liệu CSDL.
  - **Mục 8 (Lỗi Console đỏ / React Warning / AntD v5 Warning):** Đã kiểm tra và **sửa dứt điểm trực tiếp trên `HRM.Frontend` (27 file)** chỉ ở lớp UI/props (không thay đổi logic nghiệp vụ, không chạm phân hệ GA).

---

## TÓM TẮT ĐIỀU HÀNH (EXECUTIVE SUMMARY)

| Mức độ | Số lượng | Mảng tập trung chính | Trạng thái |
|:---|:---:|:---|:---|
| **CRITICAL** | **4** | Lệch 6 cột bảng lương & double-count thưởng Tết (`C-01`), chữ giả `OT >40h = 7.10h` in lên mọi phiếu lương (`C-02`), `"Văn phòng"` bị nhận nhầm thành `PRODUCTION` (`C-03`), không chặn OT trùng ca chính & nhân đôi trần OT 2 đầu (`C-04`) | Chờ duyệt sửa Đợt 1 |
| **HIGH** | **18** | 2 lỗ hổng phân quyền/tải file `/uploads/*` (`H-01..02`), 4 lỗi đối soát OT (`H-03..06`), 4 lỗi phân ca & nhóm ca lai (`H-07..10`), 3 lỗi Timesheet Engine (`H-11..13`), 4 lỗi bảng lương/PDF/8 kẽ hở Khóa kỳ lương (`H-14..17`), 1 cụm lỗi Keep-Alive & `BaseTable` (`H-18`) | Chờ duyệt sửa Đợt 1–2 |
| **MEDIUM** | **24** | Rò rỉ thông tin phụ trên `TeamShiftGroups`, lệch quyền `IsPrint`/`2005_HR_SHIFT_SETUP`, thiếu tự kiểm tra duyệt chéo, chia phép qua ngày 11 theo lịch dương, `BulkStatus` bỏ qua revoke, `sp_TS_01/03/05` edge cases, form/filter/i18n Frontend | Chờ duyệt sửa Đợt 3 |
| **LOW** | **8** | Stale `DepartmentCode`, fallback `"ADMIN"`, ước tính ngày phép FE, log lịch sử/export, backfill dữ liệu công cũ trước `sp_TS_05`, console silencer `app.tsx` | Chờ duyệt sửa Đợt 3 |
| **Console / UI Warnings (Mục 8)** | **27 file** | `AutoComplete`/`Input maxLength`, `Checkbox` thiếu `onChange`, `destroyOnClose`, `Card bordered`, `InputNumber addonAfter`, `useForm` chưa mount, unhandled Promise, `Tooltip` bọc nút `disabled`, cột Table thiếu `key` | **ĐÃ SỬA & XÁC MINH (`TSC=0`, `ESLint=0`, `AST=0`)** |

### Kết quả kiểm chứng toàn vẹn dữ liệu thực tế trên `HRM_TEST_DB`
- **Toàn vẹn `HR_WorkSummary`:** `0` bản ghi trùng cặp `(UserCode, WorkDate)` (tính idempotent của `MERGE` đạt).
- **Toàn vẹn `HR_ShiftGroupMembers`:** `0` nhân viên đang nằm đồng thời ở >1 nhóm active (`UseFlag = 1`).
- **Đối soát `HR_WorkSummary.OtHours` vs `SUM(HR_WorkSummaryOtDetails.OtHours)`:** `0` dòng lệch trong tháng 12/2026; các dòng lịch sử tháng 11/2026 (trước khi có `sp_TS_05`) có `OtHours > 0` nhưng `DetailOtSum = 0` và đang dựa vào SQL fallback.
- **Nhóm quyền thực tế:** `ESS_USERS` (`1.014` user), `ESS_DEPT_HR` (`18` user — 100% đều đã có kèm `ESS_USERS`), `HR_MGMT` (`7` user), `Administrator` (`3` user). Tồn tại 2 nhóm quyền cũ `DEPT_OT_COORDINATOR` (`2` user) và `DEPT_SHIFT_COORDINATOR` (`2` user) vẫn đang `UseFlag = 1`.
- **Phòng ban lai khối MI:** `SMPS_MI` (`270` NV), `SMPS_SUPPORT_MI` (`2` NV), `SMPS_TECH_MI` (`40` NV) đều đang cấu hình `Division = 'PROD'` và `DepartmentType = N'Sản xuất'`.
- **Danh mục loại phép (`HR_LeaveTypes`):** Đang kích hoạt `P01..P08` (có lương, riêng `P01` trừ quỹ phép năm) và `P10..P15` (không lương; `P06`/`P12` đặt `AllowSelfRequest = 0`; mã `P09` không có bản ghi active).

---

## PHẦN 1: SƠ ĐỒ LUỒNG TỔNG THỂ THỰC TẾ (ESS-HR → HR)

```mermaid
flowchart TD
    subgraph ESS["1. Tầng ESS & ESS_DEPT_HR (Frontend)"]
        E1["/ess/user-overview (1001)"]
        E2["/ess/work-schedule (1002)"]
        E3["/ess/daily-work-time (1003)"]
        E4["/ess/my-payslip (1005)"]
        E5["/ess/my-timeoff (1007)"]
        E6["/ess/my-ot (1008)"]
        E7["/ess/team-ot (1009 - ESS_DEPT_HR)"]
        E8["/ess/team-shift-groups (1010 - ESS_DEPT_HR)"]
        E9["/ess/team-timeoff (1011 - ESS_DEPT_HR)"]
    end

    subgraph HRUI["2. Tầng Quản Trị Nhân Sự HR (Frontend)"]
        H1["/hr/departments & /hr/employees & /hr/contracts"]
        H2["/hr/shift-setup & /hr/shift-groups & /hr/work-calendar"]
        H3["/hr/timeoff-requests (2008) & /hr/ot-registration (2009)"]
        H4["/hr/machine-records (2007) & /hr/shift-punch-sessions (2014)"]
        H5["/hr/work-summary (2006) & /hr/work-time-report (2010)"]
        H6["/hr/payroll (2004) & /hr/user-department-scopes (2015)"]
    end

    subgraph BE["3. Tầng API, Phân Quyền & Compliance (.NET 8)"]
        B1["JWT + HasPermission + UserDepartmentScopeResolver"]
        B2["HrPolicyComplianceHelper (Policy, Calendar, OT/Leave Rules)"]
        B3["HansolAnnualLeaveHelper (Quỹ phép ngày 11, Ứng -3 / -12)"]
        B4["HrApprovalWorkflowService (Duyệt 1-2 cấp -> HR duyệt cuối)"]
        B5["PayrollPeriodLockHelper (Khóa IsPublished = 1)"]
        B6["PayrollExcelParser + MyPayslipService + LibreOfficePdfConverter"]
    end

    subgraph DB["4. CSDL Nghiệp Vụ & Động Cơ Tính Công (SQL Server)"]
        D1["HR_Employees / HR_Departments / HR_WorkShifts / HR_WorkCalendar"]
        D2["HR_ShiftGroups / HR_ShiftGroupMembers / HR_ShiftGroupHistories"]
        D3["HR_WorkRequests (Nghỉ phép) & HR_OtRegistrations (Tăng ca)"]
        D4["HR_MachineRecords (BioStar Sync Worker 48h)"]
        ENG["sp_CalculateTimesheetEngine (1 Transaction)"]
        S1["sp_TS_01_CleanPunches -> HR_CleanedPunches"]
        S2["sp_TS_02_BuildShiftRoster -> HR_DailyShiftRoster"]
        S3["sp_TS_03_PairPunchSessions -> HR_DailyPunchSessions"]
        S4["VW_HR_TimesheetCalc + sp_TS_04_SyncWorkSummary -> HR_WorkSummary"]
        S5["sp_TS_05_SplitOtBuckets -> HR_WorkSummaryOtDetails (9 mức % OT)"]
        D5["HR_PayrollPeriod & HR_PayrollEmployeeMonthly & HR_PayrollSalaryItem"]
    end

    E5 & E9 --> B1
    E6 & E7 --> B1
    E8 --> B1
    H1 & H2 & H3 & H4 & H5 & H6 --> B1

    B1 --> B2 & B3 & B4 & B5
    B2 & B3 & B4 --> D3
    B1 --> D1 & D2
    H4 --> D4

    D1 & D2 & D3 & D4 --> ENG
    ENG --> S1 --> S2 --> S3 --> S4 --> S5

    S4 & S5 --> H5
    S4 & S5 --> E2 & E3
    D3 --> E5 & E6 & E7 & E9 & H3

    H6 -->|"Import template_Salary.xlsx"| B6
    B6 --> D5
    D5 -->|"Publish IsPublished = 1"| B5
    D5 -->|"Template_MySalary.xlsx -> PDF"| B6 --> E4
```

---

## PHẦN 2: MA TRẬN PHÂN QUYỀN THỰC TẾ & TRUY VẾT IDOR

### 2.1. Ma trận `Role × Màn hình × API × Phạm vi dữ liệu` (Đối chiếu Live DB `SYS_AuthorGroupMapping` & Controller `[HasPermission]`)

> Ký hiệu quyền: **S** = `IsSearch`, **C** = `IsCreate`, **U** = `IsUpdate`, **D** = `IsDelete`, **P** = `IsPrint`. Ký hiệu `—` = không được cấp quyền.

| Menu / Màn hình | ProgramKey | API Backend chính | `ESS_USERS` (1014) | `ESS_DEPT_HR` (18) | `HR_MGMT` (7) | `Administrator` (3) | Phạm vi dữ liệu API | Trạng thái Bảo mật |
|:---|:---|:---|:---:|:---:|:---:|:---:|:---|:---|
| `/ess/user-overview` | `1001_ESS_OVERVIEW` | `/api/ess/user-overview/*` | `S` | `—` *(qua ESS_USERS)* | `S` | `S C U D P` | Self (`JWT UserCode`) | **AN TOÀN** |
| `/ess/work-schedule` | `1002_ESS_WORK_SCHEDULE` | `/api/ess/work-schedule/*` | `S` | `—` *(qua ESS_USERS)* | `S` | `S C U D P` | Self (`JWT UserCode`) | **LỆCH QUYỀN NHẸ** (`M-02`: gọi `my-timeoff/balance`, có endpoint `ot-request` chết) |
| `/ess/daily-work-time` | `1003_ESS_DAILY_WORK_TIME` | `/api/ess/daily-work-time/*` | `S` | `—` *(qua ESS_USERS)* | `S` | `S C U D P` | Self (`JWT UserCode`) | **AN TOÀN** |
| `/ess/my-payslip` | `1005_ESS_MY_PAYSLIP` | `/api/ess/my-payslip/*` | `S` *(P=False)* | `—` *(qua ESS_USERS)* | `S` *(P=False)* | `S C U D P` | Self (`JWT UserCode`) | **IDOR AN TOÀN** — nhưng PDF/Excel dùng `IsSearch` thay vì `IsPrint` (`M-02`) |
| `/ess/my-timeoff` | `1007_ESS_MY_TIMEOFF` | `/api/ess/my-timeoff/*` | `S C U D` | `—` *(qua ESS_USERS)* | `S C U D P` | `S C U D P` | Self (`JWT UserCode`) | **AN TOÀN** |
| `/ess/my-ot` | `1008_ESS_MY_OT` | `/api/ess/my-ot/*` | `S` | `—` *(qua ESS_USERS)* | `S` | `S C U D` | Self (`JWT UserCode`) | **AN TOÀN** |
| `/ess/team-ot` | `1009_ESS_TEAM_OT` | `/api/ess/team-ot/*` | `—` | `S C U D P` | `S C U D P` | `S C U D P` | Dept Scope (`DepartmentId` + `SYS_UserDepartmentScopes`) | **AN TOÀN IDOR** (có điểm lệch nhỏ `L-01` khi NV chuyển bộ phận) |
| `/ess/team-shift-groups` | `1010_ESS_TEAM_SHIFT_GROUPS` | `/api/ess/team-shift-groups/*` | `—` | `S C U D P` | `S C U D P` | `S C U D P` | Dept Scope | **RÒ RỈ PHỤ (`M-01`)**: `preview-paste` trả `DepartmentId`; `AddMembers` rò tên phòng ban & kéo được NV ngoài scope khi không chặt |
| `/ess/team-timeoff` | `1011_ESS_TEAM_TIMEOFF` | `/api/ess/team-timeoff/*` | `—` | `S C U D P` | `S C U D P` | `S C U D P` | Dept Scope | **AN TOÀN IDOR** |
| `/hr/departments` | `2001_HR_DEPT` | `/api/hr/departments/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **THIẾU GUARD (`H-01`)**: `GET /`, `/tree`, `/list` chỉ có `[Authorize]` |
| `/hr/employees` | `2011_HR_EMPLOYEES` | `/api/hr/employees/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **THIẾU GUARD (`H-01`, `H-02`)**: `GET /dropdown` chỉ `[Authorize]`; `/uploads/*` lộ hồ sơ đính kèm |
| `/hr/contracts` | `2002_HR_CONT` | `/api/hr/contracts/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/shift-setup` | `2005_HR_SHIFT_SETUP` | `/api/hr/shift-setup/*` | `—` | `—` | `S P` **(C/U/D=False!)** | `S P` **(C/U/D=False!)** | Company | **LỆCH DB (`M-02`)**: DB đang khóa C/U/D cả `HR_MGMT` lẫn `Admin` |
| `/hr/shift-groups` | `2012_HR_SHIFT_GROUPS` | `/api/hr/shift-groups/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/work-calendar` | `2013_HR_WORK_CALENDAR` | `/api/hr/work-calendar/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/machine-records` | `2007_HR_MACHINE_RECORDS` | `/api/hr/machine-records/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/shift-punch-sessions` | `2014_HR_SHIFT_PUNCH_SESSIONS` | `/api/hr/shift-punch-sessions/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/leave-types` | `2003_HR_LEAV` | `/api/hr/leave-types/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/timeoff-requests` | `2008_HR_TIMEOFF_REQUESTS` | `/api/hr/time-off/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **LỆCH NHẸ (`M-03`)**: HR có thể tự duyệt đơn của chính mình |
| `/hr/ot-registration` | `2009_HR_OT_REGISTRATION` | `/api/hr/ot-registration/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **LỆCH NHẸ (`M-03`)**: HR có thể tự duyệt OT của chính mình |
| `/hr/work-summary` | `2006_HR_WORK_SUMMARY` | `/api/hr/work-summary/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **LỆCH NHẸ (`M-02`)**: `revoke-leave-day` chỉ check `2006:IsUpdate`, không check `2008:IsUpdate` |
| `/hr/work-time-report` | `2010_HR_WORK_TIME_REPORT` | `/api/hr/work-time-report/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/payroll` | `2004_HR_PAYROLL` | `/api/hr/payroll/*` | `—` | `—` | `S C U D P` | `S C U D P` | Company | **AN TOÀN** |
| `/hr/user-department-scopes` | `2015_HR_USER_DEPT_SCOPES` | `/api/hr/user-department-scopes/*` | `—` | `—` | `S U` | `S U` | Company | **AN TOÀN** |
| `/hr/announcements` | `2016_HR_ANNOUNCEMENTS` | `/api/hr/announcements/*` | `—` | `—` | `S C U D` | `S C U D` | Company (HR-only category) | **AN TOÀN** |

> **Lưu ý nhóm quyền cũ trong DB:** `DEPT_OT_COORDINATOR` (ID `3009`, 2 user đang gán) và `DEPT_SHIFT_COORDINATOR` (ID `3010`, 2 user đang gán) vẫn đang `UseFlag = 1` dù nghiệp vụ đã gom về `ESS_DEPT_HR` (`3011`). Ngoài ra, cả 6 endpoint của `MyMealOrderController.cs` (dù thuộc ESS-GA) cũng chỉ có `[Authorize]` mà không có `[HasPermission("1004_ESS_MEAL_ORDER")]`.

### 2.2. Kết quả kiểm thử tấn công IDOR / Leo thang đặc quyền

| Vectơ tấn công thử nghiệm | Đối tượng kiểm thử | Kết quả | Chi tiết kỹ thuật |
|:---|:---|:---:|:---|
| Sửa `userCode` tải PDF/Excel phiếu lương người khác | `GET /api/ess/my-payslip/*` | **AN TOÀN** | `MyPayslipController` luôn lấy `UserCode` từ JWT claim `NameIdentifier`, không nhận `userCode` từ query/body. |
| Sửa `id` đơn nghỉ phép / OT để xem/sửa/hủy đơn người khác | `MyTimeOffController`, `MyOtController` | **AN TOÀN** | Mọi câu SQL lọc cứng `AND UserCode = @CurrentUserCode`. |
| `ESS_DEPT_HR` truyền `departmentId`/`departmentCode`/`targetUserCode` của phòng khác | `TeamTimeOffController`, `TeamOtController` | **AN TOÀN** | `UserDepartmentScopeResolver` nạp danh sách phòng ban hợp lệ từ DB (phòng chính + `SYS_UserDepartmentScopes` + cây phòng con) và chặn 403/loại bỏ mọi NV ngoài scope. |
| `ESS_DEPT_HR` truyền `userCodes` phòng khác vào `TeamShiftGroups` | `TeamShiftGroupsController` | **RÒ RỈ PHỤ (`M-01`)** | `preview-paste` trả về `departmentId` thực của NV ngoài phòng; thông báo lỗi `AddMembers`/`CreateGroup` rò tên phòng ban; một số nhánh kéo thành viên chưa kiểm chặt phòng nguồn. |
| `ESS_USER` gọi trực tiếp danh mục nhân viên & cây phòng ban | `GET /api/hr/employees/dropdown`, `GET /api/hr/departments/*` | **CÓ LỖ HỔNG (`H-01`)** | Thiếu `[HasPermission]`, bất kỳ user đăng nhập nào cũng tải được danh sách toàn bộ NV và sơ đồ phòng ban công ty. |
| `ESS_USER` đoán/truy cập trực tiếp URL file đính kèm nhân sự | `GET /uploads/Employee/document/*`, `/uploads/Users/document/*` | **CÓ LỖ HỔNG (`H-02`)** | Static file middleware tại `Program.cs:296-353` phục vụ mọi file trong `D:\DATA_HRM` chỉ cần có JWT, vượt mặt `[HasPermission("2011_HR_EMPLOYEES", "IsSearch")]` của `EmployeeController.DownloadAttachment`. |
| Người dùng ẩn danh liệt kê ảnh đại diện | `GET /api/sys/users/avatar/{userCode}` | **RÒ RỈ PHỤ (`M-04`)** | Gắn `[AllowAnonymous]`, cho phép dò mã nhân viên hợp lệ không cần đăng nhập. |

---

## PHẦN 3: BẢNG TỔNG HỢP TOÀN BỘ VẤN ĐỀ PHÁT HIỆN (CRITICAL → LOW)

| Mã | Mảng | Mức độ | Vị trí (File + Dòng / Hàm / SP) | Tóm tắt vấn đề & Tác động |
|:---|:---:|:---:|:---|:---|
| **C-01** | 6 | **CRITICAL** | `HRM.Backend/Domains/HR/Helpers/PayrollExcelParser.cs:215-279`, `PayrollService.cs:640`, `MyPayslipService.cs:563` | Lệch 6 cột OT/Phụ cấp đêm khi đọc `template_Salary.xlsx`, bỏ sót toàn bộ phụ cấp thử việc (`AE..AO`) & `BONUS_NX`, và cộng trùng `BONUS_TET` vào `TotalC_Amount`. |
| **C-02** | 6 | **CRITICAL** | `HRM.Backend/wwwroot/Excel_Import/Template_MySalary.xlsx` (`B37`), `MyPayslipService.cs:517-522` | Ô `B37` chứa text mẫu cố định `"OT >40h = 150%: 0.00h, 200%: 7.10h..."` nên điều kiện `IsEmpty()` luôn sai → **in dữ liệu OT giả lên 100% phiếu lương Excel/PDF**. |
| **C-03** | 2, 4 | **CRITICAL** | `HRM.Backend/Domains/HR/Helpers/HrPolicyComplianceHelper.cs:236-241` | `ResolveEmployeePolicyAsync` thiếu từ khóa `"VĂN PHÒNG"` / `"VAN PHONG"` trong khi `EmployeeService` lưu `"Văn phòng"` → NV văn phòng không có ShiftGroup bị coi là `PRODUCTION` (sai ngày nghỉ phép T7 & sai hệ số OT T7). |
| **C-04** | 3 | **CRITICAL** | `HrPolicyComplianceHelper.cs:590-849`, `VW_HR_TimesheetCalc` (`V20261225_05:277-286`) | Không kiểm tra OT trùng khung giờ ca hành chính trên `WEEKDAY`; đồng thời 1 đơn OT trùm qua cả 2 đầu ca bị cộng `PlannedHours` vào cả `ApprovedPreHours` lẫn `ApprovedPostHours` → **nhân đôi trần OT duyệt**. |
| **H-01** | 1 | **HIGH** | `EmployeeController.cs:47-52`, `DepartmentController.cs:29-36`, `MyMealOrderController.cs:29-123` | Thiếu `[HasPermission]` trên endpoint dropdown nhân viên, cây phòng ban và 6 API đặt cơm → bất kỳ `ESS_USER` nào cũng xuất được danh bạ toàn công ty. |
| **H-02** | 1 | **HIGH** | `HRM.Backend/Program.cs:296-353` | Middleware `/uploads/*` phục vụ tự do thư mục `D:\DATA_HRM` (gồm cả `Employee/document/*`, `Users/document/*`) chỉ cần đăng nhập, vượt qua phân quyền `2011_HR_EMPLOYEES`. |
| **H-03** | 3 | **HIGH** | `HrPolicyComplianceHelper.cs:676` | Kiểm tra trùng đơn OT chỉ lọc `ot.WorkDate = @WorkDate`, bỏ sót xung đột xuyên nửa đêm giữa OT sáng sau ca đêm ngày `D` với đơn OT ngày `D+1`. |
| **H-04** | 3 | **HIGH** | `VW_HR_TimesheetCalc:489-540`, `sp_TS_04_SyncWorkSummary:189-240` | OT ngày nghỉ/Lễ không cắt theo khung `[PlannedStartTime..PlannedEndTime]`; ghi ngược `ActualHours` bị lệch khi có 1 đơn (ghi raw chưa cắt trần) hoặc >1 đơn (bỏ sót `UnpaidBreakMinutes`). |
| **H-05** | 3 | **HIGH** | `TeamOtService.cs:883-899` vs `sp_TS_03_PairPunchSessions` | Logic trừ giờ ăn trưa OT cuối tuần/Lễ lệch giữa gợi ý Frontend (`rawStayMins >= 300`) và Engine SQL (trừ theo giao cắt chính xác `[BreakStartTime..BreakEndTime]`: 54p VP / 60p SX). |
| **H-06** | 3 | **HIGH** | `OtRegistrationService.cs:380-447` (`ApproveBatchAsync`) | Duyệt hàng loạt OT không chạy lại `CheckOtComplianceAsync`; kiểm tra thai sản chỉ đọc `HR_EmployeeMaternities`, bỏ sót đơn nghỉ `P13` đã duyệt. |
| **H-07** | 4 | **HIGH** | `WorkScheduleQueries.sql:28-74,128-136`, `TeamOtService.cs:713`, `sp_TS_02_BuildShiftRoster:176-198`, `EmployeeService.cs:162,688` | Xử lý sai bộ phận lai `MI` và chính sách theo tháng: gán cứng 1 `@EmpPolicyId` cho cả tháng, bỏ `CompensatedDate`, `TeamOtCalendar` truyền `userCode=null`, `sp_TS_02` hardcode `'MI'` = `PRODUCTION`. |
| **H-08** | 4 | **HIGH** | `ShiftGroupsRepository.cs:111-165`, `OtPortalQueries.sql:84`, `ShiftPunchSessionQueries.sql:198-205` | Xoay ca tương lai ghi đè ngay `HR_ShiftGroups.ShiftId` làm màn hình nhóm ca/OT hiển thị sớm ca tương lai; `EffectiveTo` hữu hạn gây hổng lịch; `OR gm.UseFlag = 1` gây loang nhóm ca về quá khứ. |
| **H-09** | 4 | **HIGH** | `ShiftGroupsService.cs:640,825,852-895,997,1126,1279` | Toàn vẹn `HR_ShiftGroupMembers`: race condition gây lỗi HTTP 500 (`SqlException 2601`), ngày gán hồi tố chồng lấn bản ghi cũ `UseFlag=0`, Hoán đổi nhóm âm thầm xóa lịch `PENDING_OUT`, `BulkRotateShifts` không atomic, dùng `DateTime.Today` (UTC trong Docker) thay vì giờ VN `+7`. |
| **H-10** | 4 | **HIGH** | `ShiftSetupService.cs`, `DepartmentService.cs`, `ShiftGroupsService.cs`, `sp_TS_02`, `OtPortalQueries.sql:643` | Ngừng hoạt động Ca làm việc/Phòng ban/Nhóm ca thiếu kiểm tra ràng buộc và phá vỡ truy vấn lịch sử (`INNER JOIN ... WHERE UseFlag = 1`); `SHIFT_EHS_DAY` chưa được bảo vệ khỏi tắt/xóa. |
| **H-11** | 5 | **HIGH** | `VW_HR_TimesheetCalc:103-115, 206-217` | Giảm 60p nuôi con nhỏ/mang thai có 2 lỗi nghiêm trọng: (a) `IsPregnant = 1` không lọc theo khoảng ngày → trừ hồi tố cả quá khứ; (b) `HR_EmployeeDependents` (`<12` tháng) không kiểm giới tính Nữ → áp dụng cả cho nhân viên Nam. |
| **H-12** | 5 | **HIGH** | `sp_TS_02_BuildShiftRoster:263` (`#TargetPair02`) | Nhân viên nghỉ việc giữa tháng (`Status = 0`, `ResignDate = 15/12`) có `IsActiveEmp = 0` nên chạy lại công kỳ 01–15/12 sẽ làm **mất toàn bộ dòng `ABSENT` và `HOLIDAY` trước ngày nghỉ việc**. |
| **H-13** | 5 | **HIGH** | `sp_TS_05_SplitOtBuckets:167-177,241-263`, `VW_HR_TimesheetCalc:253-270` | (a) Gộp nhiều đơn OT bằng `MIN(Start)..MAX(End)` làm nối liền 2 khung OT rời nhau; (b) `sp_TS_05` không trừ `MidShiftOutMinutes`/`PostShiftGapMinutes` khi chia giờ vào từng bậc %. |
| **H-14** | 6 | **HIGH** | `MyPayslipService.cs`, `PayrollService.cs`, `PayslipPreviewModal.tsx:168` | Lỗi thứ cấp Phiếu lương: ô `E8:E11` hardcode `"-"`, `TotalA_Hours`/`TotalB_Hours` cộng lẫn ngày + giờ, khoản điều chỉnh âm hiện `"-"`, `UpdateEmployeeSalaryAsync` lệch tổng header và hardcode `"HR"`, modal preview ghi sai địa chỉ (`Thái Nguyên`) và hiển thị số người phụ thuộc thành `0 ₫`. |
| **H-15** | 6 | **HIGH** | `WorkSummaryQueries.sql:259-265`, `WorkTimeReportQueries.sql:265` | Sửa tay bảng công xóa sạch `HR_WorkSummaryOtDetails` (dồn mất OT đêm/lễ bù về cột ngày); `OtTypeCode` tùy chỉnh khiến cả 9 cột OT về 0; báo cáo hardcode `21.0` ngày công chuẩn. |
| **H-16** | 6 | **HIGH** | `LibreOfficePdfConverter.cs:175-186`, `Dockerfile` | Lộ file `.xlsx` chứa PII lương ra `%TEMP%` khi Interop lỗi ngoài `try/finally`, không có timeout Interop (3 request treo = DoS PDF), hỏng hoàn toàn trên Linux Docker (thiếu `libreoffice`), tham số `fileNamePrefix` chưa sanitize, thiếu `CancellationToken`. |
| **H-17** | 6 | **HIGH** | 7 Service & `BioStarDailySyncWorker.cs:238` | **8 lỗ hổng Khóa kỳ lương (`IsPublished = 1`)** + lỗi **Reverse Lock Self-DoS**: tác vụ đồng bộ BioStar 48h ngày 11–12 đụng ngày 10 đã chốt lương làm ngắt toàn bộ sync BioStar trong 48 giờ. |
| **H-18** | 7 | **HIGH** | `KeepAliveTabs`, ~57/60 Modal/Drawer, `PermissionGuard`, `BaseTable` | Modal/Drawer không gắn `&& isActive` nên nổi đè sang tab khác; không auto-refresh khi quay lại tab; `PermissionGuard(disableOnly)` không khóa nút bên trong `Tooltip`/`Popconfirm`; `BaseTable` có 4 lỗi (`rowKey` string/number, bỏ qua `rowClassName` ở `dataSource` mode, thiếu lựa chọn `20 / trang`, lệch STT trang 2+). |
| **M-01..M-24** | 1–7 | **MEDIUM** | Chi tiết ở Phần 4 | Xem danh sách đầy đủ 24 lỗi MEDIUM trong Phần 4 (theo từng mảng 1..7). |
| **L-01..L-08** | 1–7 | **LOW** | Chi tiết ở Phần 4 | Xem danh sách đầy đủ 8 lỗi LOW trong Phần 4 (theo từng mảng 1..7). |

---

## PHẦN 4: CHI TIẾT KIỂM TOÁN 7 MẢNG NGHIỆP VỤ

### Mảng 1: Kiến trúc Phân quyền & Cô lập Dữ liệu

1. **`[H-01]` [HIGH] Thiếu `[HasPermission]` trên các API danh mục HR & ESS Meal Order**
   - **Vị trí:** `HRM.Backend/Domains/HR/Controllers/EmployeeController.cs:47-52` (`GET /api/hr/employees/dropdown`), `HRM.Backend/Domains/HR/Controllers/DepartmentController.cs:29-36` (`GET /api/hr/departments`, `/tree`, `/list`), `HRM.Backend/Domains/ESS/Controllers/MyMealOrderController.cs:29-123` (6 endpoints).
   - **Kịch bản tái hiện:** Dùng token JWT của tài khoản `ESS_USERS` cơ bản gọi trực tiếp `GET /api/hr/employees/dropdown` hoặc `GET /api/hr/departments/tree` → Server trả `200 OK` kèm danh sách nhân sự & sơ đồ tổ chức toàn công ty.
   - **Đề xuất sửa:** Gắn `[HasPermission("2011_HR_EMPLOYEES", "IsSearch")]` cho dropdown nhân viên HR (hoặc chỉ cho phép các role quản trị/HR; màn ESS chỉ gọi `/api/ess/team-*/employees` đã lọc theo `DepartmentScope`), gắn `[HasPermission("2001_HR_DEPT", "IsSearch")]` cho cây phòng ban HR, và bổ sung `[HasPermission("1004_ESS_MEAL_ORDER", ...)]` (cảnh báo trước `huungociter` nếu liên quan nhánh GA/Meal).

2. **`[H-02]` [HIGH] Lộ hồ sơ/tài liệu nhân viên nhạy cảm qua static middleware `/uploads/*`**
   - **Vị trí:** `HRM.Backend/Program.cs:296-353`.
   - **Kịch bản tái hiện:** Endpoint `EmployeeController.DownloadAttachment` có `[HasPermission("2011_HR_EMPLOYEES", "IsSearch")]`, nhưng `Program.cs` mở `UseStaticFiles` cho toàn bộ thư mục gốc `D:\DATA_HRM` dưới path `/uploads/*` chỉ yêu cầu `IsAuthenticated`. Tài khoản `ESS_USERS` có thể tải trực tiếp `/uploads/Employee/document/<filename>` (CCCD, hợp đồng, hồ sơ cá nhân người khác).
   - **Đề xuất sửa:** Chặn cứng thư mục nhạy cảm (`Employee/document`, `Users/document`, `Contracts`, `Payroll`) không phục vụ qua `/uploads/*` static middleware; chỉ cho phép static đối với `avatar` / ảnh công khai, còn tài liệu nhạy cảm bắt buộc đi qua Controller có `[HasPermission]` + kiểm tra quyền sở hữu.

3. **`[M-01]` [MEDIUM] Rò rỉ thông tin & kiểm soát phòng nguồn chưa kín ở `TeamShiftGroupsService`**
   - **Vị trí:** `HRM.Backend/Domains/ESS/Services/TeamShiftGroupsService.cs` (`PreviewPasteAsync`, `AddMembersAsync`, `CreateGroupAsync`).
   - **Kịch bản tái hiện:** `ESS_DEPT_HR` dán mã NV của bộ phận khác vào `preview-paste` → response vẫn trả về `DepartmentId` thực của nhân viên đó; khi thêm/tạo nhóm bị từ chối thì thông báo lỗi trả nguyên `DepartmentName` của phòng khác; một số luồng chuyển thành viên chưa chặn chặt nguồn ngoài scope.
   - **Đề xuất sửa:** Ẩn `DepartmentId`/`DepartmentName` đối với NV ngoài scope (trả thông báo chung `"Không thuộc phạm vi quản lý"`) và khóa chặt `SourceGroup.DepartmentId ∈ ManagedDepartmentIds`.

4. **`[M-02]` [MEDIUM] Các điểm lệch phân quyền giữa Menu DB, API và Frontend `access.ts`**
   - **Vị trí:**
     - Live DB `SYS_AuthorGroupMapping`: `2005_HR_SHIFT_SETUP` đang có `IsCreate=False, IsUpdate=False, IsDelete=False` cho cả `HR_MGMT` lẫn `Administrator`!
     - `MyPayslipController.cs`: endpoint xuất PDF/Excel đang yêu cầu `1005_ESS_MY_PAYSLIP:IsSearch` thay vì `IsPrint` (trong khi DB đang gán `IsPrint=False` cho `ESS_USERS` — nếu đổi sang `IsPrint` bắt buộc phải bật `IsPrint=1` trong DB song song).
     - `WorkSchedule/index.tsx`: gọi `GET /api/ess/my-timeoff/balance` (đòi quyền `1007_ESS_MY_TIMEOFF`) dù user chỉ được cấp `1002_ESS_WORK_SCHEDULE`, đồng thời có endpoint chết `POST /api/ess/work-schedule/ot-request`.
     - `WorkSummaryController.cs`: endpoint `revoke-leave-day` chỉ check `2006_HR_WORK_SUMMARY:IsUpdate`, không yêu cầu `2008_HR_TIMEOFF_REQUESTS:IsUpdate`.
     - `HRM.Frontend/src/access.ts`: nhánh fallback trả `true` cho các route `/ess/*` không khai báo tường minh trong bảng ánh xạ menu.
   - **Đề xuất sửa:** Chuẩn hóa 1-1 bảng quyền DB ↔ Controller ↔ `access.ts`; xác nhận với HR xem `2005_HR_SHIFT_SETUP` có mở `C/U/D` cho `HR_MGMT`/`Administrator` hay không; gỡ endpoint chết `work-schedule/ot-request`.

5. **`[M-03]` [MEDIUM] Thiếu chặn tự duyệt (Self-Approval Guard) cho cán bộ HR**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/TimeOffService.cs`, `OtRegistrationService.cs`.
   - **Kịch bản tái hiện:** Nhân viên thuộc nhóm `HR_MGMT` tự nộp đơn nghỉ phép/OT rồi vào `/hr/timeoff-requests` hoặc `/hr/ot-registration` tự bấm Duyệt đơn của chính mình (`TargetUserCode == OperatorUserCode`).
   - **Đề xuất sửa:** Bổ sung kiểm tra `if (request.UserCode == operatorUserCode && !isSuperAdmin)` → từ chối tự duyệt (trừ cấu hình đặc biệt).

6. **`[M-04]` [MEDIUM] Lộ danh sách mã NV qua endpoint Avatar ẩn danh**
   - **Vị trí:** `HRM.Backend/Domains/SYS/Controllers/UserController.cs` (`[AllowAnonymous]` trên `GET /api/sys/users/avatar/{userCode}`).
   - **Đề xuất sửa:** Gắn `[Authorize]` hoặc dùng hash/opaque avatar token không đoán được `userCode`.

7. **`[L-01]` [LOW] Trôi phạm vi dữ liệu do dùng `ot.DepartmentCode` tĩnh trên đơn OT cũ**
   - **Vị trí:** `HRM.Backend/Domains/ESS/Queries/OtPortalQueries.sql` (nhân viên chuyển phòng ban nhưng đơn OT vẫn giữ `DepartmentCode` cũ).
   - **Đề xuất sửa:** Quyết định nhất quán lọc theo bộ phận tại thời điểm tạo đơn hay bộ phận hiện tại, hiển thị rõ trên UI.

8. **`[L-02]` [LOW] Fallback `"ADMIN"`, trả raw `ex.Message` & 2 nhóm quyền cũ chưa vô hiệu hóa**
   - **Vị trí:** Một số Service ghi fallback `"ADMIN"` khi thiếu claim; một số `catch` trả thẳng `ex.Message` ra client; 2 nhóm `DEPT_OT_COORDINATOR` & `DEPT_SHIFT_COORDINATOR` vẫn `UseFlag = 1`.
   - **Đề xuất sửa:** Bắt buộc lấy `UserCode` từ JWT (fail-fast `401` nếu rỗng), bọc lỗi chuẩn, và chuyển `UseFlag = 0` cho 2 nhóm cũ sau khi xác nhận 4 user đã thuộc `ESS_DEPT_HR`.

---

### Mảng 2: Luồng Xin Nghỉ Phép (`HR_WorkRequests` / `TimeOffRequests`)

1. **`[C-03]` [CRITICAL] Nhân viên `"Văn phòng"` không thuộc ShiftGroup bị phân loại nhầm thành `PRODUCTION`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/HrPolicyComplianceHelper.cs:236-241` (`ResolveEmployeePolicyAsync`) đối chiếu với `EmployeeService.cs` (`NormalizeDepartmentType`).
   - **Nguyên nhân:** `EmployeeService` chuẩn hóa giá trị lưu trong `HR_Employees.DepartmentType` là `"Văn phòng"`, nhưng `ResolveEmployeePolicyAsync` chỉ kiểm tra chuỗi `OFFICE`, `INDIRECT`, `VP`, `GIÁN TIẾP` (thiếu `"VĂN PHÒNG"` và `"VAN PHONG"`).
   - **Kịch bản tái hiện:** Nhân viên khối Văn phòng mới vào hoặc chưa gán `HR_ShiftGroupMembers` nộp đơn nghỉ phép từ Thứ 6 đến Thứ 2 (4 ngày dương lịch). Do bị phân nhầm sang `PRODUCTION` (`WeekendDays = "SUN"`), hệ thống tính Thứ 7 là ngày đi làm và trừ **3.0 ngày phép** thay vì **2.0 ngày** (đồng thời mọi đơn OT Thứ 7 bị gán nhầm loại `WEEKDAY_150` thay vì `SUNDAY_200`).
   - **Đề xuất sửa:** Bổ sung `VĂN PHÒNG`, `VAN PHONG`, `ADMIN`, `STAFF` vào điều kiện nhận diện `OFFICE` trong `ResolveEmployeePolicyAsync`, đồng thời thống nhất 1 hàm helper dùng chung cho cả C# và SQL (`sp_TS_02`).

2. **`[M-05]` [MEDIUM] Chia ngày phép vắt qua mốc ngày 11 kỳ công theo ngày dương lịch thay vì ngày làm việc**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/HansolAnnualLeaveHelper.cs` (`DistributeDaysAcrossCycles`).
   - **Kịch bản tái hiện:** NV Văn phòng nghỉ phép năm từ Thứ 6 (09/01) đến Thứ 3 (13/01) (3 ngày công: T6, T2, T3; T7 & CN nghỉ). Hàm chia theo tỷ lệ ngày lịch dương có thể phân bổ lệch số ngày trừ giữa kỳ trước ngày 11 và kỳ từ ngày 11 (ảnh hưởng trần tích lũy 3 ngày và cắt phép ngày 11).
   - **Đề xuất sửa:** Đếm trực tiếp số ngày làm việc thực tế rơi vào từng chu kỳ `[11/(M-1)..10/M]` theo `PolicyId` + `HR_WorkCalendar` rồi mới trừ vào quỹ từng kỳ.

3. **`[M-06]` [MEDIUM] `TimeOffService.ApproveAsync` không kiểm tra lại trùng ngày & trần `DaysPerYear` các loại phép ngoài `P01`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/TimeOffService.cs` (`ApproveAsync`).
   - **Kịch bản tái hiện:** Nhân viên gửi 2 đơn `PENDING` cho các loại phép có hạn mức năm khác `P01` (ví dụ phép cưới/tang/ốm có `DaysPerYear`) hoặc 2 đơn gửi trước khi có đơn mới được duyệt; khi HR duyệt hàng loạt sẽ vượt hạn mức mà không bị chặn.
   - **Đề xuất sửa:** Re-validate trùng ngày và kiểm tra tổng số ngày đã duyệt trong năm với `HR_LeaveTypes.DaysPerYear` bên trong transaction của `ApproveAsync`.

4. **`[M-07]` [MEDIUM] `IsManualLocked = 1` bị bỏ qua âm thầm khi duyệt/thu hồi đơn nghỉ phép**
   - **Vị trí:** `TimeOffService.cs` / `sp_TS_04_SyncWorkSummary`.
   - **Kịch bản tái hiện:** HR sửa tay và khóa 1 ngày công (`IsManualLocked = 1`), sau đó duyệt hoặc thu hồi đơn nghỉ phép đúng ngày đó → đơn đổi trạng thái thành công nhưng `HR_WorkSummary` không cập nhật và không cảnh báo người duyệt.
   - **Đề xuất sửa:** Trả cảnh báo rõ danh sách ngày đang `IsManualLocked = 1` trong response khi duyệt/thu hồi để HR biết cần mở khóa hoặc cập nhật tay.

5. **`[M-08]` [MEDIUM] Tách đơn khi thu hồi 1 ngày (`RevokeSingleDayAsync`) không sao chép `HR_ApprovalSteps` cho nửa đơn phía sau**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/TimeOffService.cs` (`RevokeSingleDayAsync`).
   - **Kịch bản tái hiện:** Đơn nghỉ phép 5 ngày (10–14/12) đã duyệt, HR thu hồi ngày giữa (12/12) → hệ thống tách thành 2 đơn (10–11/12 và 13–14/12), nhưng đơn mới (13–14/12) bị mất toàn bộ lịch sử bước duyệt trong `HR_ApprovalSteps`.
   - **Đề xuất sửa:** Clone bản ghi `HR_ApprovalSteps` từ đơn gốc sang bản ghi mới tách kèm ghi chú tham chiếu `SplitFromRequestId`.

6. **`[M-09]` [MEDIUM] Nuốt lỗi thật ở nhánh `catch` Frontend thành thông báo chung `"Lỗi kết nối máy chủ"`**
   - **Vị trí:** `HRM.Frontend/src/pages/ESS/MyTimeOff/index.tsx`, `TeamTimeOff/index.tsx`, `HR/TimeOffRequests/index.tsx`.
   - **Kịch bản tái hiện:** Backend trả lỗi validation `400 Bad Request` dạng ASP.NET `ModelState` (`errors: { ... }`) hoặc có lỗi JS trong callback `then` → `catch` chỉ đọc `err?.response?.data?.message` (rỗng) rồi hiển thị `"Lỗi kết nối máy chủ"`, gây hiểu nhầm mất mạng.
   - **Đề xuất sửa:** Chuẩn hóa 1 hàm `extractApiErrorMessage(err)` đọc lần lượt `response.data.message` → `response.data.errors` (ModelState) → `err.data.message` → `err.message`.

7. **`[L-03]` [LOW] `estimatedDays` trên Modal nghỉ phép tính theo ngày dương lịch**
   - **Vị trí:** `MyTimeOff/index.tsx:138-159`, `TeamTimeOffModal.tsx:132-155`, `LeaveRequestModal.tsx:90-115`, `HR/TimeOffRequests/index.tsx:177-198`.
   - **Kịch bản tái hiện:** Chọn T6 → T2 (4 ngày dương lịch), UI tạm hiển thị `4 ngày` trong khi Backend sẽ trừ `2` (VP) hoặc `3` (SX).
   - **Đề xuất sửa:** Gọi API preview nhẹ hoặc ghi chú rõ `4 ngày lịch (số ngày trừ phép thực tế sẽ tự trừ ngày nghỉ tuần & Lễ)`.

---

### Mảng 3: Luồng Đăng ký & Duyệt Tăng ca (`HR_OtRegistrations`)

1. **`[C-04]` [CRITICAL] Không kiểm tra OT trùng giờ ca hành chính trên `WEEKDAY` & nhân đôi trần OT khi 1 đơn trùm qua 2 đầu ca**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/HrPolicyComplianceHelper.cs:590-849` (`CheckOtComplianceAsync`) và `VW_HR_TimesheetCalc` (`V20261225_05:277-286`, CTE `aSplit`).
   - **Kịch bản tái hiện:**
     1. Người dùng tạo đơn OT ngày thường khung `10:00–14:00` (trùng hoàn toàn ca `07:30–18:00`) → `CheckOtComplianceAsync` không hề kiểm tra giao cắt với `HR_WorkShifts.StartTime..EndTime` và vẫn cho tạo/duyệt!
     2. Người dùng tạo 1 đơn OT duy nhất `05:30–18:30` (`PlannedHours = 4.0h`) cho ca `06:00–14:00`: trong `VW_HR_TimesheetCalc`, vì `PlannedStart < ShiftStart` VÀ `PlannedEnd > ShiftEnd` đều đúng, SQL cộng `PlannedHours = 4.0` vào **CẢ `ApprovedPreHours` lẫn `ApprovedPostHours`** → tổng trần OT duyệt tăng gấp đôi thành **`8.0h`**.
   - **Đề xuất sửa:**
     - Trong `CheckOtComplianceAsync`: trên `WEEKDAY`, bắt buộc kiểm tra khung OT không được chồng lấn `[ShiftStart..ShiftEnd]` (chỉ cho phép trước ca `End <= ShiftStart` hoặc sau ca `Start >= ShiftEnd`; nếu muốn OT 2 đầu phải tách 2 đơn riêng hoặc tính phần giao ngoài ca chính xác).
     - Trong `VW_HR_TimesheetCalc` (`aSplit`): tính `ApprovedPreHours` bằng phần giao `MIN(PlannedEnd, ShiftStart) - PlannedStart` và `ApprovedPostHours` bằng `PlannedEnd - MAX(PlannedStart, ShiftEnd)`, tuyệt đối không cộng nguyên `ot.PlannedHours` vào cả 2 nhánh.

2. **`[H-03]` [HIGH] Điểm mù kiểm tra trùng OT xuyên nửa đêm giữa ngày `D` và `D+1`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/HrPolicyComplianceHelper.cs:676`.
   - **Kịch bản tái hiện:** Nhân viên ca đêm ngày `24/12` đăng ký OT sau ca `05:36–07:36` (tức sáng `25/12`, gắn `WorkDate = 2026-12-24`). Sau đó tiếp tục đăng ký 1 đơn OT khác gắn `WorkDate = 2026-12-25` khung `06:00–08:00`. Vì SQL chỉ lọc `WHERE ot.WorkDate = @WorkDate`, hệ thống bỏ lọt 1.6 giờ trùng lắp thực tế.
   - **Đề xuất sửa:** Chuyển khoảng thời gian đơn OT sang tuyệt đối `DATETIME2` (`ActualStartDateTime`, `ActualEndDateTime`) và kiểm tra chồng lấn trong cửa sổ `WorkDate IN (@WorkDate - 1, @WorkDate, @WorkDate + 1)`.

3. **`[H-04]` [HIGH] OT ngày nghỉ/Lễ bỏ qua khung giờ duyệt (`[PlannedStart..PlannedEnd]`) & ghi ngược `ActualHours` sai ở `sp_TS_04`**
   - **Vị trí:** `VW_HR_TimesheetCalc:489-540` và `sp_TS_04_SyncWorkSummary:189-240`.
   - **Kịch bản tái hiện:** Chủ nhật NV được duyệt OT sáng `08:00–12:00` (`4h`), nhưng NV nghỉ sáng rồi chiều `13:00–17:00` mới vào quẹt thẻ. `VW_HR_TimesheetCalc` không đối soát khung giờ duyệt mà chỉ lấy `MIN(DailyRawOtHours, DailyPlannedOtHours)` → vẫn tính đủ `4h` OT. Ngoài ra, trong `sp_TS_04`, khi `DailyCount = 1` hệ thống ghi `DailyRawOtHours` (chưa cắt trần `PlannedHours`) ngược về `HR_OtRegistrations.ActualHours`; khi `DailyCount > 1` lại không trừ `UnpaidBreakMinutes`.
   - **Đề xuất sửa:** Đối soát giao cắt khung giờ `[CheckIn..CheckOut] ∩ [PlannedStart..PlannedEnd]` trừ giờ nghỉ trưa tương ứng cho cả ngày nghỉ/Lễ; khi ghi ngược `ActualHours` luôn lấy đúng giá trị đã cắt trần và đã trừ nghỉ trưa.

4. **`[H-05]` [HIGH] Lệch công thức trừ giờ ăn trưa OT cuối tuần/Lễ giữa Gợi ý UI và Engine SQL**
   - **Vị trí:** `HRM.Backend/Domains/ESS/Services/TeamOtService.cs:883-899` (`GetTeamActualPunchHintsAsync`) vs `sp_TS_03_PairPunchSessions`.
   - **Kịch bản tái hiện:** NV làm OT Chủ nhật từ `07:30–12:30` (đúng `300` phút, có hoặc không xuyên giờ ăn trưa tùy ca). `TeamOtService` trừ cứng giờ ăn khi `rawStayMins >= 300`, trong khi `sp_TS_03` tính phần giao cắt thực tế với `[BreakStartTime..BreakEndTime]` (54p VP / 60p SX) → số giờ hiển thị ở gợi ý đăng ký khác với số giờ chốt trên `HR_WorkSummary`.
   - **Đề xuất sửa:** Đồng bộ `GetTeamActualPunchHintsAsync` dùng đúng thuật toán giao cắt `[BreakStartTime..BreakEndTime]` của `HR_WorkShifts` như `sp_TS_03`.

5. **`[H-06]` [HIGH] Duyệt hàng loạt OT bỏ qua kiểm tra compliance & bỏ sót nghỉ thai sản `P13`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/OtRegistrationService.cs:380-447` (`ApproveBatchAsync`) và `HrPolicyComplianceHelper.cs`.
   - **Kịch bản tái hiện:** Trong khoảng thời gian từ lúc gửi đơn đến lúc HR duyệt, nhân viên phát sinh thai sản (`P13` trong `HR_WorkRequests`) hoặc có đơn OT khác được duyệt trước — `ApproveBatchAsync` duyệt thẳng mà không gọi lại `CheckOtComplianceAsync`, và kiểm tra thai sản hiện chỉ đọc `HR_EmployeeMaternities` mà không đối chiếu đơn `P13` đã duyệt.
   - **Đề xuất sửa:** Gọi lại `CheckOtComplianceAsync` cho từng đơn trong `ApproveBatchAsync` (trả danh sách lỗi chi tiết nếu vi phạm) và bổ sung kiểm tra `HR_WorkRequests` có `RequestType = 'P13' AND Status = 'APPROVED'`.

6. **`[M-10]` [MEDIUM] `BulkStatusAsync` cho phép xóa mềm trực tiếp đơn OT đã `APPROVED`, bỏ qua quy trình thu hồi & khóa kỳ lương**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/OtRegistrationService.cs` (`BulkStatusAsync`).
   - **Đề xuất sửa:** Chặn xóa mềm đơn `APPROVED` qua `BulkStatusAsync` (bắt buộc đi qua `RevokeAsync` có kiểm tra khóa kỳ lương và tính lại công).

7. **`[M-11]` [MEDIUM] Tạo đơn OT đơn lẻ/hỗn hợp nhiều bộ phận có thể gán sai `OtType`**
   - **Vị trí:** `OtRegistrationService.cs` (`CreateAsync` thiếu `ClassifyWorkDateAsync`), `TeamOtModal.tsx` & `HR/OtRegistration/components/OtModal.tsx` (chọn nhiều NV gồm cả VP và SX trong 1 ngày Thứ 7 chỉ hiển thị/gửi 1 `OtType` chung).
   - **Đề xuất sửa:** Luôn tính lại `OtType` độc lập cho **từng nhân viên** theo `ResolveEmployeePolicyAsync` ở Backend cả trong `CreateAsync` lẫn `CreateBatchAsync`.

8. **`[M-12]` [MEDIUM] Lỗi chọn nhiều ngày OT sáng sau ca đêm trên `TeamOtModal.tsx:483`**
   - **Vị trí:** `HRM.Frontend/src/pages/ESS/TeamOt/components/TeamOtModal.tsx:483`.
   - **Kịch bản tái hiện:** Đăng ký OT nhiều ngày cho ca đêm khung sáng `04:00–06:00` (sau ca đêm ngày trước), logic kiểm tra ngày nghỉ trên modal có thể loại nhầm ngày hợp lệ hoặc gán nhầm `WorkDate`.
   - **Đề xuất sửa:** Gắn cờ tường minh `isPostNightShiftMorning` dựa theo `IsOvernight` của ca đang áp dụng thay vì suy đoán thuần theo giờ.

9. **`[M-13]` [MEDIUM] Kiểm tra `PlannedHours` lỏng (`+0.15h`, không có cận dưới) & `[L-04]` [LOW] `IsManualLocked=1` bị bỏ qua âm thầm**
   - **Vị trí:** `HrPolicyComplianceHelper.cs`, `OtRegistrationService.cs`.
   - **Đề xuất sửa:** Bắt buộc `0.5h <= PlannedHours <= (SpanMinutes - BreakMinutes) / 60.0` (chỉ dung sai làm tròn `0.01h`), và cảnh báo khi duyệt OT trúng ngày đã `IsManualLocked = 1`.

---

### Mảng 4: Danh mục Ca, Phân ca Nhóm & Lịch làm việc (`HR_WorkShifts`, `ShiftGroups`, `HR_WorkCalendar`)

1. **`[H-07]` [HIGH] Xử lý sai bộ phận lai (`MI`) & gán cứng 1 `PolicyId` cho cả tháng**
   - **Vị trí:**
     - `HRM.Backend/Domains/ESS/Queries/WorkScheduleQueries.sql:28-74, 128-136`
     - `HRM.Backend/Domains/ESS/Services/TeamOtService.cs:713` (`GetTeamOtCalendarAsync`)
     - `dbo.sp_TS_02_BuildShiftRoster:176-198`
     - `HRM.Backend/Domains/HR/Services/EmployeeService.cs:162, 688`
   - **Kịch bản tái hiện:**
     - Một bộ phận lai như `MI` có cả nhóm Văn phòng (nghỉ T7–CN) và nhóm Sản xuất (làm T7, nghỉ CN), hoặc 1 NV đổi từ nhóm VP sang nhóm SX ngày 15 của tháng: `WorkScheduleQueries.sql` chỉ resolve 1 biến scalar `@EmpPolicyId` duy nhất cho cả tháng (và không xét `CompensatedDate` trong `HR_WorkCalendar`).
     - `sp_TS_02_BuildShiftRoster:176-198` hardcode điều kiện phòng `'MI'` sang `PRODUCTION`, bỏ qua trường hợp NV nhóm VP thuộc phòng MI.
     - `TeamOtService.GetTeamOtCalendarAsync:713` gọi phân loại lịch với `userCode = null` nên mặc định toàn bộ về `PRODUCTION`.
     - `EmployeeService` khi `DepartmentType` rỗng sẽ tự copy `HR_Departments.Division` làm mất độ phân giải theo từng nhóm/NV.
   - **Đề xuất sửa:** Thống nhất ưu tiên giải `PolicyId` theo từng ngày `WorkDate`: **(1) Ca của ShiftGroup hiệu lực đúng ngày `WorkDate` → (2) `HR_Employees.DepartmentType` → (3) `HR_Departments.Division`**; loại bỏ hardcode `'MI'` trong `sp_TS_02`; bổ sung `CompensatedDate` vào `WorkScheduleQueries.sql`.

2. **`[H-08]` [HIGH] Xoay ca tương lai ghi đè sớm `HR_ShiftGroups.ShiftId` & lỗi loang lịch sử `OR gm.UseFlag = 1`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Repositories/ShiftGroupsRepository.cs:111-165`, `OtPortalQueries.sql:84` (`GetTeamShiftGroupsForOt`), `ShiftPunchSessionQueries.sql:198-205`.
   - **Kịch bản tái hiện:**
     - Ngày 26/12 HR lên lịch xoay nhóm A từ Ca Ngày sang Ca Đêm hiệu lực từ `01/01/2027`. `ShiftGroupsRepository` cập nhật thẳng cột `HR_ShiftGroups.ShiftId = Ca Đêm` ngay lập tức → từ 26–31/12, màn hình `/ess/team-shift-groups`, `/hr/shift-groups` và form điền sẵn giờ OT `/ess/team-ot` đều hiển thị nhầm nhóm A là Ca Đêm!
     - Nếu cấu hình `EffectiveTo` hữu hạn cho lịch nhóm, sau ngày hết hạn nhóm bị rơi vào khoảng trống không có lịch.
     - Trong `ShiftPunchSessionQueries.sql:198-205`, điều kiện `OR gm.UseFlag = 1` khiến nhân viên mới chuyển sang nhóm mới bị truy vấn ngược lại gắn tên nhóm mới cho các phiên chấm công cũ tháng trước.
   - **Đề xuất sửa:** Tính `CurrentShiftId` động theo `HR_ShiftGroupSchedules` ứng với `GETDATE()` (giờ VN) khi hiển thị danh sách nhóm và gợi ý OT; chỉ đổi `HR_ShiftGroups.ShiftId` khi `EffectiveFrom <= Today` (hoặc bỏ dùng cột denormalized này); xóa nhánh `OR gm.UseFlag = 1` trong `ShiftPunchSessionQueries.sql`.

3. **`[H-09]` [HIGH] 5 rủi ro toàn vẹn dữ liệu trên `HR_ShiftGroupMembers` & múi giờ UTC trong Docker**
   - **Vị trí:** `HRM.Backend/Domains/HR/Services/ShiftGroupsService.cs:640, 825, 852-895, 997, 1126, 1279`.
   - **Kịch bản tái hiện:**
     1. `AddMembersAsync:852-895` đọc kiểm tra tồn tại bên ngoài transaction → 2 người cùng thêm 1 NV gây `SqlException 2601` (HTTP 500) chưa được bắt.
     2. Gán ngày hiệu lực hồi tố (`AssignedDate < ngày chốt lịch sử`) chồng lấn khoảng `EffectiveFrom..EffectiveTo` của bản ghi lịch sử `UseFlag = 0` → `sp_TS_02` chọn mơ hồ `TOP 1` làm đổi ca quá khứ âm thầm.
     3. `SwapGroupMembersAsync:1126` (Hoán đổi thành viên 2 nhóm) không kiểm tra hoặc âm thầm xóa/ghi đè các lịch chuyển nhóm tương lai (`PENDING_OUT`) của thành viên.
     4. `BulkRotateShiftsAsync` lặp cập nhật từng nhóm không bọc trong 1 transaction chung → lỗi giữa chừng gây đảo ca dở dang (nửa xưởng đổi ca, nửa xưởng không đổi).
     5. Dùng `DateTime.Today` tại 4 vị trí (`640, 825, 997, 1279`) — khi chạy trên Linux Docker (UTC), từ `00:00` đến `06:59` sáng giờ VN sẽ bị lệch lùi 1 ngày.
   - **Đề xuất sửa:** Bọc toàn bộ `AddMembers`, `TransferMembers`, `SwapGroupMembers`, `BulkRotateShifts` trong transaction có `UPDLOCK/HOLDLOCK`; chặn chồng lấn ngày hồi tố với bản ghi lịch sử; cảnh báo hoặc chặn khi thành viên đang có `PENDING_OUT` trong Swap; chuẩn hóa dùng `VietnamTimeHelper.Today` (`UTC+7`).

4. **`[H-10]` [HIGH] Ngừng hoạt động Ca / Phòng ban / Nhóm ca phá vỡ dữ liệu lịch sử & bỏ sót kiểm tra đơn chờ duyệt**
   - **Vị trí:** `ShiftSetupService.cs`, `DepartmentService.cs`, `ShiftGroupsService.cs`, `sp_TS_02_BuildShiftRoster`, `OtPortalQueries.sql:643`.
   - **Kịch bản tái hiện:**
     - Ngừng hoạt động 1 ca làm việc cũ → `sp_TS_02` dùng `INNER JOIN HR_WorkShifts ... WHERE UseFlag = 1` nên chạy lại công quá khứ sẽ mất ca; đồng thời chưa kiểm tra đơn `HR_OtRegistrations` `PENDING` và mã `SHIFT_EHS_DAY` chưa có trong danh sách ca hệ thống được bảo vệ.
     - Ngừng hoạt động 1 phòng ban → chưa kiểm tra đơn nghỉ phép/OT `PENDING` và bản ghi `SYS_UserDepartmentScopes` đang trỏ vào phòng đó.
     - Ngừng hoạt động 1 nhóm ca → `OtPortalQueries.sql:643` lọc `g.UseFlag = 1` làm mất nhóm lịch sử.
   - **Đề xuất sửa:** Trong `sp_TS_02` và các truy vấn lịch sử, bỏ `UseFlag = 1` khi `JOIN` sang danh mục ca/nhóm đã từng phân lịch; bổ sung kiểm tra đơn `PENDING` + `SYS_UserDepartmentScopes` khi xóa/ngừng phòng ban và đưa `SHIFT_EHS_DAY` vào danh mục ca bảo vệ.

5. **`[M-14]` [MEDIUM] Thiếu đồng bộ `HR_ShiftGroupHistories` & giới hạn âm thầm khi xuất Excel**
   - **Vị trí:** `HRM.Backend/Domains/HR/Queries/EmployeeQueries.sql`, `ShiftGroupsService.cs` (`ExportGroupsExcelAsync`).
   - **Chi tiết:** (a) Nghỉ việc/chuyển phòng/xóa NV trong `EmployeeQueries.sql` đóng `HR_ShiftGroupMembers` nhưng không ghi log `HR_ShiftGroupHistories`; (b) chuyển `PENDING_IN` ghi `OldShift = NULL`; (c) Hoán đổi 2 nhóm ghi action `TRANSFER_MEMBERS` thay vì `SWAP_MEMBERS`; (d) Xuất Excel dùng `.Take(25)` sheet và `TOP 1000` lịch sử (âm thầm cắt bớt không cảnh báo), và bỏ sót thành viên `PENDING_IN`.
   - **Đề xuất sửa:** Ghi đủ `HR_ShiftGroupHistories` ở mọi điểm biến động, dùng `SWAP_MEMBERS`, và bỏ giới hạn cắt ngầm `.Take(25)` hoặc thông báo rõ cho người dùng.

---

### Mảng 5: Đồng bộ Chấm công → Tổng hợp Công (`sp_CalculateTimesheetEngine`)

1. **`[H-11]` [HIGH] Lỗi giảm 60 phút nuôi con nhỏ / mang thai: áp dụng hồi tố cả quá khứ & áp dụng cho cả nhân viên NAM**
   - **Vị trí:** `dbo.VW_HR_TimesheetCalc:103-115` và `206-217`.
   - **Kịch bản tái hiện:**
     1. Điều kiện `OR (ISNULL(m.IsPregnant, 0) = 1)` trong `VW_HR_TimesheetCalc` **không có điều kiện lọc ngày** (`WorkDate >= PregnancyStartDate`) → khi 1 nhân viên nữ cập nhật trạng thái mang thai tháng 12/2026 và HR chạy lại bảng công tháng 06/2026, toàn bộ tháng 06 cũng bị giảm 60p/ngày và tính nhầm đi trễ/về sớm/OT!
     2. Điều kiện kiểm tra con nhỏ `< 12 tháng` từ `HR_EmployeeDependents` **không kiểm tra giới tính `Gender = N'Nữ'`** → nhân viên **Nam** khai báo con mới sinh làm người phụ thuộc giảm trừ gia cảnh sẽ được tự động giảm 60 phút làm việc/ngày như chế độ thai sản/nuôi con nhỏ của lao động nữ!
   - **Đề xuất sửa:** Thêm `AND UPPER(LTRIM(RTRIM(ISNULL(e.Gender,'')))) IN (N'NỮ', 'NU', 'F', 'FEMALE')` cho cả nhánh `HR_EmployeeDependents` lẫn `HR_EmployeeMaternities`, và ràng buộc khoảng ngày hiệu lực `WorkDate BETWEEN m.PregnancyStartDate AND ISNULL(m.PregnancyEndDate, '9999-12-31')` (tương tự mốc tháng thứ 7 theo BLLĐ 2019).

2. **`[H-12]` [HIGH] Nhân viên nghỉ việc giữa tháng bị mất dòng `ABSENT` và `HOLIDAY` khi chạy lại công đầu tháng**
   - **Vị trí:** `dbo.sp_TS_02_BuildShiftRoster:263` (nhánh xây `#TargetPair02`).
   - **Kịch bản tái hiện:** Nhân viên làm việc bình thường đến 15/12 (có 1 ngày nghỉ không quẹt thẻ ngày 05/12 và 1 ngày Lễ ngày 10/12), sau đó nghỉ việc ngày 16/12 (`Status = 0`, `ResignDate = '2026-12-16'`). Cuối tháng HR chạy lại `sp_CalculateTimesheetEngine` cho kỳ 11/12–10/01: vì `Status = 0` nên `IsActiveEmp = 0`, `#TargetPair02` chỉ giữ các ngày có quẹt thẻ/đơn từ và **bỏ sạch các ngày `ABSENT` / `HOLIDAY` trước ngày `ResignDate`**.
   - **Đề xuất sửa:** Sửa điều kiện tuyển nhân viên theo từng ngày `d.WorkDate`: `e.JoinDate <= d.WorkDate AND (e.ResignDate IS NULL OR d.WorkDate < e.ResignDate)` thay vì lọc tĩnh bằng `e.Status = 1` cho cả dải ngày.

3. **`[H-13]` [HIGH] Gộp `MIN(Start)..MAX(End)` 2 khung OT rời nhau & `sp_TS_05` không trừ giờ ra ngoài giữa ca khi tách 9 mức % OT**
   - **Vị trí:** `dbo.sp_TS_05_SplitOtBuckets:167-177, 241-263` và `dbo.VW_HR_TimesheetCalc:253-270`.
   - **Kịch bản tái hiện:**
     - Nhân viên có 2 đơn OT không liền nhau trong cùng 1 ngày (ví dụ `06:00–08:00` và `18:00–20:00`): nhánh `MIN(Start)..MAX(End)` nối thành một dải liên tục `06:00–20:00`, làm sai phần giao cắt thực tế.
     - Trong `sp_TS_05_SplitOtBuckets`, `NetOverlapMinutes` không trừ `MidShiftOutMinutes` / `PostShiftGapMinutes`, dẫn đến phân bổ tỷ trọng giờ giữa các bậc 150%/200%/210% lệch so với giờ công thực tế ở `HR_WorkSummary` (dù bước scale cuối ép tổng khớp nhưng tỷ lệ từng bậc % bị méo).
   - **Đề xuất sửa:** Đối soát giao cắt trên từng đơn OT riêng lẻ (không gộp `MIN..MAX`) và trừ khoảng trống không làm việc trước khi phân bổ vào bảng 9 hệ số `HR_WorkSummaryOtDetails`.

4. **`[M-15]` [MEDIUM] Khử nhiễu quẹt thẻ BioStar theo cửa sổ 15 giây cố định bỏ lọt nhịp quẹt vắt qua mốc `:14/:16`**
   - **Vị trí:** `dbo.sp_TS_01_CleanPunches:119-123`.
   - **Kịch bản tái hiện:** NV quẹt thẻ 2 lần liên tiếp lúc `07:29:14` và `07:29:16` (chỉ cách 2 giây). Vì chia nguyên theo bội 15 giây (`0` và `1`), cả 2 lượt đều sống sót thành 2 sự kiện độc lập.
   - **Đề xuất sửa:** Dùng hàm cửa sổ `LAG(EventTime)` theo `(UserCode, DeviceId)` và loại bản ghi có `DATEDIFF(SECOND, PrevEventTime, EventTime) <= 15`.

5. **`[M-16]` [MEDIUM] Ca đêm quên quẹt ra nhưng quẹt vào sớm (`16:30–17:29`) bị ghép nhầm sang Ca Ngày hôm sau**
   - **Vị trí:** `dbo.sp_TS_03_PairPunchSessions:272`.
   - **Đề xuất sửa:** Mở rộng khung nhận diện đầu ca đêm khi nhân viên đã được phân lịch `IsOvernight = 1` trong `HR_DailyShiftRoster`.

6. **`[M-17]` [MEDIUM] Chính sách `NextDayIsHoliday` vs `NextDayIsWeekend` sau 00:00 trong `sp_TS_05_SplitOtBuckets:217-223` & `[L-05]` [LOW] Dữ liệu công tháng 11/2026 chưa có backfill `HR_WorkSummaryOtDetails`**
   - **Chi tiết:** Cần HR chốt lại quy chuẩn tính hệ số phần giờ sau `00:00` khi ca đêm giao từ Ngày thường → Chủ Nhật hoặc từ Chủ Nhật → Ngày thường (`210%` hay `270%`), và chạy script backfill `sp_TS_05` cho dữ liệu cũ nếu cần đối chiếu lịch sử trước tháng 12/2026.

---

### Mảng 6: Chốt công → Tính lương → Phiếu lương & Ma trận Khóa Kỳ Lương

#### 6.1. Lỗi CRITICAL trên Bảng lương & Phiếu lương

1. **`[C-01]` [CRITICAL] `PayrollExcelParser` đọc lệch 6 cột OT/Phụ cấp đêm, bỏ sót phụ cấp thử việc & cộng trùng `BONUS_TET`**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/PayrollExcelParser.cs:215-279`, `PayrollService.cs:640`, `MyPayslipService.cs:563`.
   - **Bảng đối chiếu trực tiếp với công thức thật trong `wwwroot/Excel_Import/template_Salary.xlsx` & `template_Payslip.xlsx`:**

| Khoản mục (`ItemCode`) | Code hiện tại (`PayrollExcelParser.cs`) | Cột đúng trong `template_Salary.xlsx` | Hệ quả sai lệch thực tế |
|:---|:---|:---|:---|
| `PROB_NIGHT_ALLOW` (PC Đêm 30% thử việc) | Đọc cột `78–79` (`BZ/CA` = OT Đêm 200% thử việc) | Cột `68 / 72` (`BP / BT`) | Hiện tiền OT 200% vào mục Phụ cấp đêm 30% |
| `PROB_OT_NIGHT_200` (OT Đêm 200% thử việc) | Đọc cột `80–81` (`CB/CC` = OT Đêm 210% thử việc) | Cột `78–79` (`BZ / CA`) | Đẩy OT 210% sang dòng 200% |
| `PROB_OT_NIGHT_210` (OT Đêm 210% thử việc) | Hardcode `0, 0` | Cột `80–81` (`CB / CC`) | **Mất trắng dòng OT Đêm 210% thử việc** |
| `OFF_NIGHT_ALLOW` (PC Đêm 30% chính thức) | Đọc cột `96–97` (`CR/CS` = OT Đêm 200% chính thức) | Cột `70 / 74` (`BR / BV`) | Hiện tiền OT 200% vào mục Phụ cấp đêm 30% |
| `OFF_OT_NIGHT_200` (OT Đêm 200% chính thức) | Đọc cột `98–99` (`CT/CU` = OT Đêm 210% chính thức) | Cột `96–97` (`CR / CS`) | Đẩy OT 210% sang dòng 200% |
| `OFF_OT_NIGHT_210` (OT Đêm 210% chính thức) | Hardcode `0, 0` | Cột `98–99` (`CT / CU`) | **Mất trắng dòng OT Đêm 210% chính thức** |
| Phụ cấp thử việc (`AE..AO`) | Bỏ qua hoàn toàn (chỉ đọc cột chính thức `46–56`) | Cột `31–41` (`AE..AO`) | NV thử việc mất hiển thị toàn bộ phụ cấp |
| `BONUS_NX` (Thưởng năng suất) | Hardcode `0, 0` | Cột `61` (`BI`) | Mất mục thưởng trên phiếu lương |
| `OFF_LEAVE_70` (Giờ nghỉ 70%) | Giờ hardcode `0` | Cột `159` (`FC`) | Sai giờ công nghỉ 70% |
| `DEDUCT_INS_SALARY` (Lương đóng BH) | Chỉ lấy cột `7` (`G`) | Tổng nền đóng BH (`G+H+K+Q+R`) | Hiển thị sai nền lương đóng BHXH |
| `TotalC_Amount` (`PayrollService:640`, `MyPayslipService:563`) | Cộng toàn bộ `ItemsC` gồm cả `BONUS_TET` | `BM13 = SUM(BI13:BL13) - BK13` / `H36 = SUM(H15:H35) - H30` | **Cộng trùng `BONUS_TET` làm lệch Tổng C so với Excel gốc!** |

   - **Đề xuất sửa:** Sửa lại chính xác toàn bộ bảng ánh xạ chỉ số cột theo `template_Salary.xlsx`, tách hoặc cộng gộp chuẩn phụ cấp thử việc/chính thức, và loại `BONUS_TET` ra khỏi tổng `TotalC_Amount` cho khớp 100% công thức `BM13`/`H36`.

2. **`[C-02]` [CRITICAL] Text mẫu `"OT >40h = 150%: 0.00h, 200%: 7.10h..."` in cứng lên 100% phiếu lương Excel & PDF**
   - **Vị trí:** `HRM.Backend/wwwroot/Excel_Import/Template_MySalary.xlsx` (ô `B37`) và `HRM.Backend/Domains/ESS/Services/MyPayslipService.cs:517-522`.
   - **Kịch bản tái hiện:** Trong file template gốc, ô `B37` đã chứa sẵn chuỗi mẫu `"OT >40h = 150%: 0.00h, 200%: 7.10h, 270%: 0.00h, 300%: 0.00h"`. Code `MyPayslipService.cs:518` kiểm tra `if (ws.Cell("B37").IsEmpty())` mới ghi đè dữ liệu thật — do ô `B37` KHÔNG bao giờ rỗng, nhánh ghi dữ liệu thật **không bao giờ chạy**, khiến **mọi nhân viên trong công ty** khi tải Excel hoặc xem PDF đều thấy dòng giả `200%: 7.10h`!
   - **Đề xuất sửa:** Xóa điều kiện `if (ws.Cell("B37").IsEmpty())` (luôn ghi đè giá trị tính từ dữ liệu lương thực tế của nhân viên, hoặc ghi rỗng nếu không có OT >40h) và làm sạch dữ liệu mẫu trong `Template_MySalary.xlsx`.

#### 6.2. Các lỗi HIGH về Phiếu lương, Đối soát 9 mức % OT & Chuyển đổi PDF

3. **`[H-14]` [HIGH] Cụm lỗi thứ cấp hiển thị Phiếu lương & Sửa lương HR**
   - **Vị trí:** `MyPayslipService.cs`, `PayrollService.cs` (`UpdateEmployeeSalaryAsync`), `HRM.Frontend/src/pages/HR/Payroll/components/PayslipPreviewModal.tsx:168`.
   - **Chi tiết:** (a) Các ô `E8:E11` bị hardcode `"-"`; (b) `TotalA_Hours` / `TotalB_Hours` cộng trộn giữa đơn vị **ngày** và **giờ**; (c) khoản điều chỉnh âm (`< 0`, ví dụ truy thu) bị ẩn thành `"-"`; (d) một số chỗ map theo chuỗi `ItemName` dễ gãy thay vì `ItemCode`; (e) `UpdateEmployeeSalaryAsync` không đồng bộ lại header tổng khi sửa item và hardcode audit actor `"HR"`; (f) `PayslipPreviewModal.tsx:168` in địa chỉ nhà máy `Thái Nguyên` (sai với Đồng Nai) và format số người phụ thuộc thành tiền `0 ₫`.
   - **Đề xuất sửa:** Sửa toàn bộ 6 điểm hiển thị & tính tổng theo `ItemCode`, đồng bộ lại `Header` trong transaction của `UpdateEmployeeSalaryAsync`, lấy đúng `OperatorCode` từ JWT và sửa địa chỉ + đơn vị người phụ thuộc trên UI.

4. **`[H-15]` [HIGH] Sửa tay bảng công làm mất toàn bộ chi tiết 9 mức % OT & báo cáo hardcode `21.0` ngày chuẩn**
   - **Vị trí:** `HRM.Backend/Domains/HR/Queries/WorkSummaryQueries.sql:259-265`, `WorkTimeReportQueries.sql:265`.
   - **Kịch bản tái hiện:**
     - HR mở `/hr/work-summary` chỉnh sửa 1 dòng công (ví dụ sửa `Note` hoặc chỉnh tay số giờ) → `WorkSummaryQueries.sql:259-265` thực thi `DELETE FROM dbo.HR_WorkSummaryOtDetails` rồi chèn lại 1 dòng tổng duy nhất theo loại ngày → **xóa sạch chi tiết OT Đêm 200%/210%/270%/390% và Lễ bù 200%/270%**, dồn hết về cột ngày; nếu nhập `OtTypeCode` tùy chỉnh thì cả 9 cột % OT trên `/ess/daily-work-time` và `/hr/work-time-report` đều về `0`.
     - `WorkTimeReportQueries.sql:265` chia tỷ lệ hoàn thành công bằng hằng số `21.0` thay vì số ngày làm việc thực tế trong kỳ công của `PolicyId`.
   - **Đề xuất sửa:** Cho phép chỉnh sửa chi tiết từng bậc % OT hoặc giữ nguyên tỷ lệ phân bổ `HR_WorkSummaryOtDetails` khi người dùng chỉ sửa thông tin không đổi `OtHours`; tính số ngày công chuẩn động từ `HR_WorkCalendar` + `PolicyId`.

5. **`[H-16]` [HIGH] 5 rủi ro nghiêm trọng trong `LibreOfficePdfConverter.cs` (Lộ PII file tạm, DoS, hỏng trên Linux Docker)**
   - **Vị trí:** `HRM.Backend/Domains/HR/Helpers/LibreOfficePdfConverter.cs:175-186` và `HRM.Backend/Dockerfile`.
   - **Chi tiết:**
     1. Nếu nhánh Excel COM Interop ném lỗi trước khi vào `try/finally`, file `.xlsx` chứa đầy đủ PII lương vẫn nằm lại vĩnh viễn trong `%TEMP%`.
     2. Excel COM Interop không có cơ chế timeout — chỉ cần 3 lượt mở PDF bị treo dialog/COM thì `SemaphoreSlim(3,3)` kẹt vĩnh viễn (DoS toàn bộ tính năng xem PDF phiếu lương).
     3. Không kiểm tra `/usr/bin/soffice` và `Dockerfile` chưa cài `libreoffice` + font tiếng Việt → hỏng 100% khi deploy container Linux.
     4. `fileNamePrefix` nối thẳng vào `ProcessStartInfo.Arguments` chưa sanitize; `MaxConcurrentConversions` cấu hình không được đọc mà hardcode `new SemaphoreSlim(3, 3)`; thiếu `CancellationToken` và thiếu `WaitForExit()` sau `Kill()`.
   - **Đề xuất sửa:** Bọc toàn bộ vòng đời file tạm trong `try/finally` từ thời điểm tạo; dùng `ArgumentList` thay vì ghép chuỗi `Arguments`; đặt timeout cho cả Interop lẫn LibreOffice (kèm `-env:UserInstallation=file:///...` duy nhất mỗi tác vụ và `WaitForExit(5000)` sau `Kill`); bổ sung cài đặt `libreoffice-calc` + font `fonts-dejavu`/`fonts-liberation` vào `Dockerfile`.

#### 6.3. `[H-17]` [HIGH] Ma trận 8 Lỗ hổng Khóa Kỳ Lương Đã Công Bố (`IsPublished = 1`)

| # | Điểm thao tác / Luồng | Vị trí | Kẽ hở phát hiện | Rủi ro |
|:---:|:---|:---|:---|:---|
| 1 | Duyệt/Từ chối Cấp 1 (Trưởng bộ phận) | `HrApprovalWorkflowService.cs:318-412` (`ProcessDeptLevelDecisionAsync`) | Không gọi `EnsureDateRangeNotPublishedAsync` | Đơn của kỳ đã chốt lương vẫn đổi trạng thái duyệt cấp 1 |
| 2 | Sửa thông số Ca làm việc | `ShiftSetupService.cs:115-450` | Sửa `TotalWorkHours`/`IsOvernight`/`BreakMinutes` live-joined vào báo cáo công | Báo cáo công/OT kỳ đã chốt bị thay đổi số liệu hiển thị |
| 3 | Sửa cấu hình Loại nghỉ phép | `LeaveTypeService.cs` | Sửa cờ `IsPaid` live-joined vào báo cáo công | Báo cáo công kỳ đã chốt bị đổi giữa nghỉ có lương / không lương |
| 4 | Sửa/Xóa/Hủy lịch Phân ca nhóm | `ShiftGroupsService.cs:356,471,616,830,1006,1116,1303` | `DeleteGroup`, đổi `status`, `effectiveTo`, gán hồi tố, `CancelPending` bỏ qua kiểm tra khóa kỳ lương | Thay đổi lịch ca của kỳ lương đã chốt |
| 5 | Thêm/Sửa dữ liệu quẹt thẻ xuyên nửa đêm | `MachineRecordsService.cs:131,179,205,279` | Quẹt thẻ lúc `04:30` sáng ngày `11` (kỳ mới) thuộc ca đêm ngày `10` (kỳ cũ đã chốt) nhưng chỉ check ngày `11` | Chạy lại engine làm thay đổi phiên ca đêm ngày `10` đã chốt lương |
| 6 | **BioStar Sync 48h (Reverse Lock Self-DoS!)** | `BioStarDailySyncWorker.cs:238` | Worker chạy cửa sổ lùi 48h vào ngày `11–12` chạm ngày `10` đã `IsPublished = 1` → ném exception khóa kỳ lương làm **abort toàn bộ đồng bộ BioStar suốt 48 giờ**! | **Mất dữ liệu chấm công toàn nhà máy trong 2 ngày đầu kỳ lương mới** |
| 7 | Sửa `ResignDate`/`DepartmentId` hồi tố | `EmployeeService.cs` | Không chặn hoặc cảnh báo khi sửa `ResignDate`/`DepartmentId` rơi vào kỳ đã chốt | Làm lệch số liệu nhân sự kỳ đã chốt nếu chạy báo cáo lại |
| 8 | Xóa mềm OT qua `BulkStatusAsync` | `OtRegistrationService.cs` | Cho phép xóa mềm đơn OT cũ không kiểm tra đầy đủ khóa kỳ lương & revoke | Mất dấu vết OT đã thanh toán |

> **Ưu tiên đặc biệt cho #6 (`BioStarDailySyncWorker.cs:238`):** Đây là rủi ro vận hành cực lớn ngay sau mỗi đợt phát hành phiếu lương ngày 10–11 hàng tháng. Cần sửa Worker tự động **cắt bỏ phần thời gian thuộc kỳ đã chốt (`publishedMaxDate`)** thay vì ném lỗi hủy cả đợt sync, chỉ đồng bộ và tính công từ `MAX(syncFrom, publishedMaxDate + 1)` trở đi!

#### 6.4. Lỗi MEDIUM & LOW Mảng 6
- **`[M-18]` [MEDIUM] Race condition tải PDF & thiếu kiểm tra `blob.type` ở `MyPayslip/index.tsx:167-215`:** Chuyển nhanh giữa 2 kỳ lương có thể hiển thị nhầm PDF của kỳ trước (thiếu `AbortController`/sequence token), và nếu server trả JSON lỗi `200`/`401` vẫn tạo blob URL gây trình xem PDF trắng thay vì đọc thông báo lỗi.
- **`[M-19]` [MEDIUM] File template mồ côi `template_Payslip.xlsx` phân kỳ với `Template_MySalary.xlsx`:** Tồn tại 2 bản template trong `wwwroot/Excel_Import/` gây nhầm lẫn khi bảo trì; cần dọn sạch hoặc ghi chú rõ file chuẩn duy nhất.
- **`[L-06]` [LOW] `LibreOfficePdfConverter` không đọc `MaxConcurrentConversions` từ cấu hình và thiếu `WaitForExit()` sau `Kill()`.**

---

### Mảng 7: Kiểm tra UI/UX & Liên thông Màn hình trên `HRM.Frontend`

1. **`[H-18]` [HIGH] 4 lỗi nền tảng về Keep-Alive, `PermissionGuard` và `BaseTable`**
   - **Vị trí:**
     - `HRM.Frontend/src/components/KeepAliveTabs/*` và ~57/60 Modal/Drawer trên các màn hình ESS-HR & HR.
     - `HRM.Frontend/src/components/PermissionGuard/index.tsx`.
     - `HRM.Frontend/src/components/BaseTable/index.tsx`.
   - **Chi tiết tái hiện:**
     1. **Modal/Drawer tràn sang tab khác khi dùng Keep-Alive:** ~57/60 Modal/Drawer mở qua React Portal (`document.body`) chỉ bind `open={modalOpen}` mà không kèm `&& isActive` (từ `useKeepAliveTab()`). Khi user đang mở Modal ở tab A rồi bấm sang tab B trên thanh Pin Tab, Modal của tab A vẫn nằm đè lên màn hình tab B!
     2. **Không tự đồng bộ dữ liệu khi quay lại tab (`isActive: false → true`):** Hiện 0 màn hình ESS-HR/HR lắng nghe sự kiện chuyển tab để làm mới dữ liệu nền (ví dụ duyệt đơn ở `/hr/timeoff-requests` rồi quay lại tab `/ess/team-timeoff` đang mở vẫn thấy trạng thái cũ cho đến khi bấm nút Tải lại).
     3. **`PermissionGuard` chế độ `disableOnly` không vô hiệu hóa nút nằm trong `<Tooltip>` hoặc `<Popconfirm>`:** `React.cloneElement` chỉ gắn `disabled: true` vào node con cấp 1 (`Tooltip`/`Popconfirm`), không truyền xuống `<Button>` bên trong.
     4. **4 lỗi trong `BaseTable`:** (a) Lệch kiểu `rowKey` string vs number gây mất đồng bộ checkbox chọn dòng ở `/hr/employees`; (b) bỏ qua prop `rowClassName` ở chế độ `dataSource` tĩnh làm mất tô nền dòng Chủ Nhật trên `/ess/daily-work-time`; (c) không chọn được `20 / trang` trong danh sách `pageSizeOptions` của ProTable; (d) cột STT tự sinh bị lệch trên trang 2+ khi dùng `dataSource` cục bộ.

2. **`[M-20]` [MEDIUM] Reset form / gọi `setFieldsValue` trước khi Modal mount (nhóm cần refactor cấu trúc form)**
   - **Vị trí:** `ESS/MyPayslip/index.tsx`, `HR/Announcements/index.tsx`, `HR/Employees/index.tsx`, `HR/ShiftSetup/components/PolicyAndOtRulesPanel.tsx`, `HR/TimeOffRequests/index.tsx` (`openCreate`/`openEdit`), `TransferMembersModal.tsx`.
   - **Tác động:** Khi mở modal lần đầu, gọi `form.setFieldsValue(...)` cùng tick trước khi `<Form>` bên trong `<Modal>` mount hoàn tất có thể bị mất giá trị khởi tạo hoặc sinh cảnh báo `useForm is not connected`. (Các điểm không đổi ngữ nghĩa đã được vá ở Mục 8; các điểm trên cần dời vào `useEffect([open])` trong Đợt 2/3).

3. **`[M-21]` [MEDIUM] Lỗi đồng bộ lọc, phân trang & double-fetch trên màn hình danh sách**
   - **Vị trí:**
     - `HR/UserDepartmentScopes/index.tsx`: double-fetch race khi khởi tạo bộ lọc.
     - `HR/ShiftSetup/index.tsx`, `ESS/TeamShiftGroups`, `HR/ShiftGroups`: tìm kiếm mới không reset về trang 1 (`current = 1`).
     - `HR/LeaveTypes/index.tsx`: đổi filter chưa qua `committedFiltersRef` đồng bộ.
     - `HR/Departments/index.tsx`: sau khi `syncManagerToEmployees` danh sách nhân sự bên dưới không tự reload.
     - Tên tham số lọc bộ phận chưa đồng nhất (`departmentId` vs `departmentCode` giữa các màn hình).

4. **`[M-22]` [MEDIUM] Hiển thị ngày/giờ & chi tiết OT chưa đồng nhất**
   - **Vị trí:** 3 modal xem chi tiết OT thiếu truyền `workDate` vào `formatTimeWindow` (làm mất nhãn `(+1 ngày)` với OT qua đêm); `BulkRotateShiftsModal` dùng format `YYYY-MM-DD` khác với `DD/MM/YYYY` ở các màn hình khác; một số nơi dùng `dayjs(startDate)` không guard null; `HrApprovalTimeline` thiếu dependency `status` trong `useEffect`.

5. **`[M-23]` [MEDIUM] Các khối `catch {}` nuốt lỗi im lặng**
   - **Vị trí:** `HR/Employees/index.tsx`, `HR/WorkTimeReport/index.tsx` (không báo `message.error` khi tải dữ liệu/export thất bại).

6. **`[M-24]` [MEDIUM] Độ phủ đa ngôn ngữ `useIntl` (VIE–KOR–ENG) chưa đồng đều**
   - **Vị trí:** 14/25 trang ESS-HR & HR viết cứng tiếng Việt chưa bọc `useIntl`; thiếu 25 khóa dịch trong `src/locales/en-US.ts` và `src/locales/ko-KR.ts` (bị che cảnh báo bởi dòng `text.includes('[React Intl] Missing message:')` trong `src/app.tsx:118`).

7. **`[L-07]` & `[L-08]` [LOW] Bộ lọc che Console toàn cục (`app.tsx:83-130`) & gọi static `message.*` / `Modal.confirm`**
   - **Vị trí:** `HRM.Frontend/src/app.tsx:83-130` và nhiều trang gọi trực tiếp `message.success/error` thay vì `App.useApp()`.
   - **Đề xuất sửa:** Chuyển dần sang `App.useApp()` ở Đợt 3, sau đó thu hẹp bộ lọc `isSuppressedWarning` trong `app.tsx` để không che giấu lỗi thật của dự án.

---

## PHẦN 5: DANH SÁCH EDGE CASES CHƯA ĐƯỢC XỬ LÝ HOẶC CÓ NGUY CƠ TÍNH SAI

| # | Tình huống biên (Edge Case) | Nguy cơ hiện tại | Mã lỗi liên quan |
|:---:|:---|:---|:---:|
| 1 | Nhân viên Văn phòng chưa gán `ShiftGroup` xin nghỉ T6–T2 hoặc làm OT T7 | Bị coi là `PRODUCTION` → trừ 3.0 ngày phép (đúng 2.0) và tính OT T7 = 150% (đúng 200%) | `C-03` |
| 2 | 1 đơn OT ngày thường nhập trùm qua giờ ca hành chính (`05:30–18:30`) | Không bị chặn trùng ca và bị nhân đôi trần duyệt (`ApprovedPre + ApprovedPost = 2 × PlannedHours`) | `C-04` |
| 3 | Nhân viên ca đêm ngày `D` đăng ký OT sáng `05:36–07:36` (ngày `D+1`) và trùng 1 đơn OT ngày `D+1` | Không phát hiện trùng chéo ngày vì SQL chỉ lọc `WorkDate = @WorkDate` | `H-03` |
| 4 | Nhân viên làm OT Chủ nhật sai khung giờ đã duyệt (duyệt sáng, đi chiều) | Vẫn được tính đủ giờ OT do `VW_HR_TimesheetCalc` không kẹp theo khung `[PlannedStart..PlannedEnd]` | `H-04` |
| 5 | Nhân viên có 2 đơn OT rời nhau trong cùng ngày (`06:00–08:00` & `18:00–20:00`) | `MIN(Start)..MAX(End)` nối thành 1 dải liên tục làm sai tách bậc % | `H-13` |
| 6 | Nhân viên Nam đăng ký con dưới 12 tháng làm người phụ thuộc | Được tự động giảm 60 phút công/ngày như lao động nữ nuôi con nhỏ | `H-11` |
| 7 | Nhân viên Nữ mới bật cờ `IsPregnant = 1` rồi HR chạy lại bảng công các tháng quá khứ | Bị trừ hồi tố 60 phút/ngày cho cả các tháng trước khi mang thai | `H-11` |
| 8 | Nhân viên nghỉ việc giữa tháng (`15/12`), cuối tháng HR chạy lại công kỳ 12 | Mất toàn bộ dòng `ABSENT` và `HOLIDAY` trong nửa đầu tháng `01–15/12` | `H-12` |
| 9 | Chuyển từ nhóm VP sang nhóm SX giữa tháng (hoặc ngược lại trong phòng lai `MI`) | Lịch tháng ESS giữ 1 `@EmpPolicyId` duy nhất; `sp_TS_02` hardcode `'MI'` là SX | `H-07` |
| 10 | Lên lịch xoay ca cho tuần sau từ hôm nay | `HR_ShiftGroups.ShiftId` bị đổi sớm khiến danh sách nhóm & gợi ý OT hiện nhầm ca tuần sau | `H-08` |
| 11 | Hoán đổi thành viên 2 nhóm khi đang có thành viên đặt lịch chuyển nhóm tương lai (`PENDING_OUT`) | Lịch `PENDING_OUT` bị xóa/ghi đè âm thầm | `H-09` |
| 12 | Chạy Backend trong Linux Docker lúc `00:00–06:59` giờ VN | `DateTime.Today` dùng UTC làm lệch lùi 1 ngày khi so sánh hiệu lực phân ca | `H-09` |
| 13 | Ngày 11–12 hàng tháng ngay sau khi HR chốt & công bố kỳ lương đến ngày 10 | `BioStarDailySyncWorker` quét lùi 48h đụng ngày 10 đã khóa → **lỗi abort toàn bộ đồng bộ BioStar suốt 48 giờ** | `H-17` |
| 14 | Ca đêm ngày 10 (kỳ cũ đã chốt) quẹt ra lúc `04:30` sáng ngày 11 (kỳ mới) | Nhập/sửa log ngày 11 không bị chặn khóa kỳ lương ngày 10 → biến đổi phiên ca đêm đã chốt lương | `H-17` |
| 15 | NV xin nghỉ phép vắt qua mốc ngày 11 (VD: T6 09/01 → T3 13/01) | Phân bổ ngày phép giữa 2 kỳ bị tính theo ngày lịch dương thay vì ngày làm việc thực tế | `M-05` |
| 16 | HR sửa tay 1 ngày công (`IsManualLocked = 1`) trên `/hr/work-summary` | Xóa sạch bảng 9 mức % `HR_WorkSummaryOtDetails` làm lệch cột OT Đêm/Lễ bù | `H-15` |
| 17 | Mọi nhân viên tải Excel/PDF phiếu lương ở `/ess/my-payslip` | Dòng `B37` luôn in giả `OT >40h = 200%: 7.10h`, và bảng lương đọc lệch 6 cột OT/Đêm + cộng trùng thưởng Tết | `C-01`, `C-02` |
| 18 | >3 nhân viên mở PDF phiếu lương cùng lúc khi Excel Interop treo hoặc chạy trên Linux | Treo vĩnh viễn hàng đợi PDF (không timeout) hoặc lỗi 500 trên Linux + rác file `.xlsx` chứa PII lương trong `%TEMP%` | `H-16` |

---

## PHẦN 6 (MỤC 8): RÀ SOÁT & SỬA DỨT ĐIỂM LỖI CONSOLE ĐỎ / REACT WARNING TRÊN `HRM.FRONTEND`

### 6.1. Phương pháp kiểm tra & Phát hiện đặc biệt
- **Ghi chú môi trường:** Chrome trên máy chưa bật cờ remote debugging (`DevToolsActivePort` không tồn tại), vì vậy đã tiến hành rà soát toàn diện **100% mã nguồn `HRM.Frontend`** bằng bộ phân tích TypeScript AST trên toàn bộ **103 file `.tsx`** + rà soát thủ công **172 file** (thuộc ESS-HR, HR, `src/components`, `src/layouts`; loại trừ phân hệ GA).
- **Phát hiện quan trọng tại `HRM.Frontend/src/app.tsx:83-130`:** Hệ thống đang gắn bộ lọc `isSuppressedWarning` che bớt các warning deprecation của AntD v5 (`destroyOnClose`, `bordered`, `addonAfter`, `useForm not connected`, `Static function`, `[React Intl] Missing message`) trên console dev, nhưng **không che được** lỗi `Passing 'maxLength' to input element directly...`, `Checkbox` thiếu `onChange`, `Disabled Button` trong `Tooltip`, cột Table thiếu `key`, và unhandled Promise rejection. Thay vì dựa vào bộ lọc che lỗi, toàn bộ các nguyên nhân gốc đã được **sửa sạch trực tiếp trong mã nguồn**.

### 6.2. Danh sách đầy đủ 27 file đã sửa trực tiếp trên `HRM.Frontend`

#### Nhóm 1 — Lỗi đỏ `Passing 'maxLength' to input element directly` & `<Checkbox checked>` thiếu `onChange` (3 file `/ess/team-ot`)
| # | File | Dòng / Vị trí | Nguyên nhân & Cách sửa đã áp dụng |
|:---:|:---|:---|:---|
| 1 | `HRM.Frontend/src/pages/ESS/TeamOt/components/TeamOtCalendarPlanner.tsx` | `AutoComplete`, `Checkbox`, `options` | Bỏ `<Input maxLength={255} />` bên trong `<AutoComplete>` (chuyển giới hạn độ dài qua rule/normalize); bổ sung `onChange` + `onClick(stopPropagation)` cho `<Checkbox checked={isChecked} />`; khử trùng `options`. |
| 2 | `HRM.Frontend/src/pages/ESS/TeamOt/components/TeamOtModal.tsx` | `AutoComplete`, `options` | Bỏ `<Input maxLength={255} />` bên trong `<AutoComplete>`, thêm `normalize` cắt 255 ký tự + rule `max: 255`; khử trùng `options`. |
| 3 | `HRM.Frontend/src/pages/ESS/TeamOt/components/TeamOtDayDrawer.tsx` | `<Drawer>` | Đổi `destroyOnClose` → `destroyOnHidden`. |

#### Nhóm 2 — AntD v5 Deprecation: `destroyOnClose` → `destroyOnHidden` (11 file)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 4 | `HRM.Frontend/src/pages/ESS/TeamShiftGroups/components/AddMembersModal.tsx` | L352 | `destroyOnClose` → `destroyOnHidden` |
| 5 | `HRM.Frontend/src/pages/ESS/TeamShiftGroups/components/CreateEditGroupModal.tsx` | L243 | `destroyOnClose` → `destroyOnHidden` |
| 6 | `HRM.Frontend/src/pages/ESS/TeamShiftGroups/components/ShiftHistoryDrawer.tsx` | L232 | `destroyOnClose` → `destroyOnHidden` *(+ Nhóm 7)* |
| 7 | `HRM.Frontend/src/pages/ESS/TeamShiftGroups/components/TransferMembersModal.tsx` | L119 | `destroyOnClose` → `destroyOnHidden` |
| 8 | `HRM.Frontend/src/pages/HR/Contracts/components/ContractPrintModal.tsx` | L134 | `destroyOnClose` → `destroyOnHidden` |
| 9 | `HRM.Frontend/src/pages/HR/ShiftGroups/components/AddMembersModal.tsx` | L348 | `destroyOnClose` → `destroyOnHidden` |
| 10 | `HRM.Frontend/src/pages/HR/ShiftGroups/components/CreateEditGroupModal.tsx` | L226 | `destroyOnClose` → `destroyOnHidden` |
| 11 | `HRM.Frontend/src/pages/HR/ShiftGroups/components/ShiftHistoryDrawer.tsx` | L224 | `destroyOnClose` → `destroyOnHidden` *(+ Nhóm 7)* |
| 12 | `HRM.Frontend/src/pages/HR/ShiftGroups/components/TransferMembersModal.tsx` | L120 | `destroyOnClose` → `destroyOnHidden` |
| 13 | `HRM.Frontend/src/pages/HR/ShiftPunchSessions/components/PunchSelectorModal.tsx` | L720 | `destroyOnClose` → `destroyOnHidden` |
| 14 | `HRM.Frontend/src/pages/HR/UserDepartmentScopes/components/AssignDepartmentModal.tsx` | L133 | `destroyOnClose` → `destroyOnHidden` *(+ Nhóm 4: gỡ `form.resetFields()` khi `!open`)* |

#### Nhóm 3 — AntD v5 Deprecation: `<Card bordered>` → `variant="outlined"` & `<InputNumber addonAfter>` → `suffix` (4 file)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 15 | `HRM.Frontend/src/pages/HR/Contracts/index.tsx` | L456 | `<Card bordered>` → `<Card variant="outlined">` |
| 16 | `HRM.Frontend/src/pages/HR/Departments/components/DepartmentDetailPanel.tsx` | L145, L176, L283 | 3 `<Card bordered>` → `<Card variant="outlined">` *(+ Nhóm 6)* |
| 17 | `HRM.Frontend/src/pages/HR/Departments/components/OrgTreePanel.tsx` | L119 | `<Card bordered>` → `<Card variant="outlined">` |
| 18 | `HRM.Frontend/src/pages/HR/Contracts/components/ContractFormDrawer.tsx` | L513 | `<InputNumber addonAfter="VNĐ" />` → `<InputNumber suffix="VNĐ" />` |

#### Nhóm 4 — React / rc-field-form Warning: `Instance created by useForm is not connected to any Form element` (6 file + #14)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 19 | `HRM.Frontend/src/pages/ESS/WorkSchedule/components/LeaveRequestModal.tsx` | L85–89 | Thêm `if (!open) return;` và dependency `open` vào `useEffect` gọi `form.setFieldValue`. |
| 20 | `HRM.Frontend/src/pages/ESS/MyTimeOff/index.tsx` | L101–145 | Dời 2 `useEffect` gọi `form.setFieldValue` xuống sau `modalOpen` và thêm guard `if (!modalOpen) return;`. |
| 21 | `HRM.Frontend/src/pages/ESS/TeamTimeOff/components/TeamTimeOffModal.tsx` | L113–128 | Thêm guard `if (!open) return;` và dependency `open` vào 2 `useEffect` gọi `form.setFieldValue`. |
| 22 | `HRM.Frontend/src/pages/HR/TimeOffRequests/index.tsx` | L215–270 | Dời 2 `useEffect` gọi `form.setFieldValue` xuống sau `formModalOpen` và thêm guard `if (!formModalOpen) return;`. |
| 23 | `HRM.Frontend/src/pages/HR/LeaveTypes/index.tsx` | L241 | Bổ sung `forceRender` cho `<Modal>` chứa `<Form form={form}>`. |
| 24 | `HRM.Frontend/src/pages/HR/Payroll/components/PayrollEditModal.tsx` | L49 | Bổ sung `forceRender` cho `<Modal>` chứa `<Form form={form}>`. |
| *(14)* | `HRM.Frontend/src/pages/HR/UserDepartmentScopes/components/AssignDepartmentModal.tsx` | L96–105 | Bỏ `else if (!open) { form.resetFields(); }` vì Modal đã bật `destroyOnHidden`. |

#### Nhóm 5 — Unhandled Promise Rejection & Memory Leak trên Drawer (1 file)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 25 | `HRM.Frontend/src/pages/HR/WorkTimeReport/components/EmployeeDetailDrawer.tsx` | L28–55 | Bổ sung cờ `let cancelled = false;`, thêm `.catch(() => { if (!cancelled) setData([]); })`, guard `setData`/`setLoading` khi unmount. |

#### Nhóm 6 — AntD `<Tooltip>` bọc trực tiếp `<Button disabled>` (1 file + #16)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 26 | `HRM.Frontend/src/components/TableActionBar/index.tsx` | L165–176, L211–222 | Khi `isDisabled` (chế độ `iconOnly`), bọc `{btn}` bằng `<span style={{ display: 'inline-block', cursor: 'not-allowed' }}>{btn}</span>` bên trong `<Tooltip>` cho nút Sửa và Xóa. |
| *(16)* | `HRM.Frontend/src/pages/HR/Departments/components/DepartmentDetailPanel.tsx` | L210–221 | Bọc `<Button danger icon={<DeleteOutlined />} disabled>` bằng `<span style={{ display: 'inline-block', cursor: 'not-allowed' }}>` trong `<Tooltip>`. |

#### Nhóm 7 — Cột Table thiếu đồng thời `key` và `dataIndex` (3 file mới + #6, #11)
| # | File | Dòng | Thay đổi |
|:---:|:---|:---:|:---|
| 27 | `HRM.Frontend/src/pages/HR/Employees/components/EmployeeImportModal.tsx` | L231, L244 | Thêm `key: 'departmentMapping'` và `key: 'positionRoleGrade'`. |
| 28 | `HRM.Frontend/src/pages/HR/WorkTimeReport/components/MonthlyMatrixTable.tsx` | L47 | Thêm `key: 'stt'` cho cột STT. |
| 29 | `HRM.Frontend/src/pages/HR/WorkTimeReport/index.tsx` | L145 | Thêm `key: 'dayNightHours'` cho cột `Ca ngày / đêm`. |
| *(6, 11)* | `ESS/TeamShiftGroups/components/ShiftHistoryDrawer.tsx` & `HR/ShiftGroups/components/ShiftHistoryDrawer.tsx` | L136 / L134 | Thêm `key: 'shiftChange'` cho cột `Thay đổi Ca / Hiệu lực`. |

*(Ghi chú: Tổng cộng **27 file duy nhất** đã chỉnh sửa — 2 file `ShiftHistoryDrawer.tsx`, `AssignDepartmentModal.tsx` và `DepartmentDetailPanel.tsx` chứa lỗi thuộc 2 nhóm nên được gộp gọn trong cùng file).*

### 6.3. Kết quả kiểm chứng sau khi sửa (Mục 8)
- `npx tsc --noEmit`: **`TSC_EXIT=0`** (0 lỗi TypeScript toàn dự án).
- `npx eslint` trên toàn bộ 27 file đã sửa: **`ESLINT_EXIT=0`** (`0 errors`; chỉ còn 1 warning cũ không liên quan trên `_propCanSearch` tại `TableActionBar/index.tsx:52`).
- **AST Re-Scan toàn bộ 103 file `.tsx` (ESS-HR, HR, Components, Layouts):** **`REMAINING_AST_ISSUES=0`** (0 `destroyOnClose`, 0 `bodyStyle`/`headStyle`, 0 `visible`, 0 `Card bordered`, 0 `InputNumber addonAfter`, 0 `AutoComplete`/`Select maxLength`, 0 `Checkbox` thiếu `onChange`, 0 `Button disabled` trực tiếp trong `Tooltip`).
- **Kiểm tra phạm vi (`git status`):** `0` file thuộc phân hệ GA bị thay đổi; `0` thay đổi mới vào logic Backend hay DB trong đợt kiểm toán này.

---

## PHẦN 7: ĐỀ XUẤT LỘ TRÌNH SỬA LỖI LOGIC AN TOÀN THEO TỪNG ĐỢT

Để đảm bảo an toàn tuyệt đối cho dữ liệu vận hành và kỳ lương chuẩn bị chốt, đề xuất chia thành **3 Đợt triển khai có kiểm thử hồi quy giữa mỗi đợt**:

### Đợt 1 — Vá Khẩn Cấp CRITICAL, Bảo mật P0 & Chống Treo Đồng Bộ Kỳ Lương (Ưu tiên triển khai NGAY)
1. **Phiếu lương & Bảng lương (`C-01`, `C-02`):**
   - Sửa chuẩn xác 6 cột OT/Phụ cấp đêm + phụ cấp thử việc + `BONUS_NX` + `OFF_LEAVE_70` + `DEDUCT_INS_SALARY` trong `PayrollExcelParser.cs`, và bỏ cộng trùng `BONUS_TET` khỏi `TotalC_Amount`.
   - Xóa điều kiện `IsEmpty()` ở `MyPayslipService.cs:518` và xóa text mẫu `B37` trong `Template_MySalary.xlsx`.
2. **Nghiệp vụ Policy & OT cốt lõi (`C-03`, `C-04`):**
   - Bổ sung `"VĂN PHÒNG"` / `"VAN PHONG"` vào `ResolveEmployeePolicyAsync` (`HrPolicyComplianceHelper.cs`).
   - Chặn OT trùng ca hành chính trên `WEEKDAY` và sửa CTE `aSplit` trong `VW_HR_TimesheetCalc` để không nhân đôi trần OT 2 đầu.
3. **Bảo mật dữ liệu nhân sự (`H-01`, `H-02`):**
   - Bổ sung `[HasPermission]` cho `EmployeeController.GetDropdown` và `DepartmentController` (`GET /`, `/tree`, `/list`).
   - Khóa middleware `/uploads/*` trong `Program.cs` không cho phép truy cập trực tiếp `Employee/document` & `Users/document`.
4. **Chống lỗi đồng bộ & tính sai công nghiêm trọng (`H-17` BioStar + `H-11`, `H-12`):**
   - Sửa `BioStarDailySyncWorker.cs:238` cắt dải ngày đã chốt thay vì abort 48h sync; khóa `ProcessDeptLevelDecisionAsync` & log xuyên đêm ngày 10–11.
   - Sửa `VW_HR_TimesheetCalc` thêm điều kiện giới tính Nữ + khoảng ngày hiệu lực mang thai (`H-11`).
   - Sửa `sp_TS_02_BuildShiftRoster` giữ lại `ABSENT`/`HOLIDAY` trước `ResignDate` cho NV nghỉ việc giữa tháng (`H-12`).

### Đợt 2 — Vá HIGH Đồng Bộ OT, Phân Ca Nhóm, PDF & Keep-Alive / `BaseTable`
1. **Đối soát OT chuẩn 3 chiều (`H-03`, `H-04`, `H-05`, `H-06`):**
   - Kiểm tra trùng OT xuyên nửa đêm bằng `DATETIME2` trong cửa sổ `D-1..D+1`.
   - Kẹp khung giờ duyệt OT cho ngày nghỉ/Lễ, sửa ghi ngược `ActualHours` ở `sp_TS_04`, đồng bộ trừ giờ ăn trưa giữa `TeamOtService` và `sp_TS_03`, gọi lại compliance khi `ApproveBatchAsync` và nhận diện `P13`.
2. **Phân ca Nhóm & Phòng ban lai `MI` (`H-07`, `H-08`, `H-09`, `H-10`):**
   - Giải `PolicyId` theo từng ngày `WorkDate` (bỏ hardcode `'MI'` ở `sp_TS_02`, sửa `WorkScheduleQueries.sql` & `TeamOtCalendar`).
   - Không ghi đè sớm `HR_ShiftGroups.ShiftId` khi xoay ca tương lai; xóa `OR gm.UseFlag = 1` ở `ShiftPunchSessionQueries.sql`.
   - Bọc transaction atomic cho `AddMembers`/`Swap`/`BulkRotate`, chuẩn hóa giờ VN `+7`, bảo vệ lịch sử khi ngừng ca/phòng ban/nhóm.
3. **Timesheet `sp_TS_05`, Phiếu lương thứ cấp, PDF & Khóa kỳ lương còn lại (`H-13`, `H-14`, `H-15`, `H-16`, `H-17`):**
   - Tách 9 mức % OT theo từng đơn riêng (bỏ `MIN..MAX`), giữ chi tiết 9 mức % khi sửa tay `WorkSummary`, sửa 6 điểm hiển thị `MyPayslip`/`PayslipPreviewModal`, sửa `LibreOfficePdfConverter` (dọn `%TEMP%`, timeout, hỗ trợ Linux Docker), và hoàn thiện các kẽ hở Khóa kỳ lương còn lại (`ShiftSetup`, `LeaveTypes`, `ShiftGroups`, `EmployeeService`).
4. **Nền tảng Frontend (`H-18`):**
   - Gắn guard `&& isActive` cho Modal/Drawer trong Keep-Alive + cơ chế refresh nhẹ khi quay lại tab.
   - Sửa `PermissionGuard(disableOnly)` và 4 lỗi nền của `BaseTable`.

### Đợt 3 — Chuẩn Hóa MEDIUM / LOW, Dọn RBAC & Đa Ngôn Ngữ
- Vá toàn bộ `M-01..M-24` và `L-01..L-08`: ẩn rò rỉ phụ `TeamShiftGroups`, đồng bộ quyền DB (`2005_HR_SHIFT_SETUP`, `1005_ESS_MY_PAYSLIP:IsPrint`, vô hiệu hóa 2 nhóm cũ `DEPT_OT_COORDINATOR` / `DEPT_SHIFT_COORDINATOR`), chặn HR tự duyệt, sửa `DistributeDaysAcrossCycles` theo ngày làm việc, chuẩn hóa `sp_TS_01` bằng `LAG()`, sửa các form pre-mount & filter/pagination Frontend, bổ sung `useIntl` + 25 key `en-US`/`ko-KR`, chuyển sang `App.useApp()` và thu hẹp bộ lọc console `app.tsx`.
