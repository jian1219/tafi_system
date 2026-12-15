# React + Vite

## TAFI Accountant accounts

Run `supabase/accountant_management.sql` in the Supabase SQL Editor after
`supabase/super_admin_login.sql` and `supabase/tafi_admin_management.sql`.
This sets up TAFI Accountant accounts and their inventory information table.
Super Admins can create Accountant accounts; signed-in Accountants can add and
view inventory entries in the Accountant Dashboard. To let Accountants view
TAFI and Branch stock, run `supabase/tafi_stock_inventory.sql` after
`supabase/tafi_admin_inventory.sql`, then run `supabase/branch_inventory.sql`
after `supabase/branch_management.sql`, `supabase/tafi_admin_management.sql`,
`supabase/tafi_stock_inventory.sql`, and `supabase/accountant_management.sql`.

## Branch daily inventory usage

Run the updated `supabase/branch_inventory.sql` after
`supabase/branch_management.sql`, `supabase/tafi_admin_management.sql`,
`supabase/tafi_stock_inventory.sql`, and `supabase/accountant_management.sql`.
Branch Admins can record each item's usage for the current day in the Daily
Inventory Log. The first beginning stock uses Branch Inventory's available
quantity; following days carry forward the previous day's ending stock. Saving
usage updates Branch Inventory automatically, and the Daily Usage History
section lets Branch Admins review saved entries by date. The Monthly Usage tab
summarizes each inventory item's total usage for a selected month. Re-run the
updated script to migrate Branch Inventory to a single Available quantity,
preserve existing available balances, create the daily log table, and update
its session-checked RPCs. Re-run `supabase/stock_request_delivery_receipt.sql`
afterward so received stock adds to Available.
Then run `supabase/branch_stock_request_batches.sql` and
`supabase/tafi_admin_deliver_stock_requests_by_branch_date.sql` so TAFI Admins
can mark all pending requests for one branch and Manila request date delivered
in a single transaction. After installing the stock request, receipt, and price
migrations, run `supabase/branch_stock_request_buffer.sql` to let Branch Admins
enter a buffer. The submitted quantity is calculated as requested quantity plus
buffer, and both values remain available in the Branch Admin request history.
The migration also snapshots each branch item's current available balance when
a request is submitted; older requests have no historical snapshot. TAFI Admins
can review the requested quantity, buffer, total, and branch stock in the stock
request and preparation tables.
After installing `supabase/branch_stock_in_records.sql`, run
`supabase/branch_admin_receive_stock_requests_batch.sql` to let Branch Admins
confirm all delivered items from the same Manila request date with one action.
TAFI Admins can use the Branch Usage Log in the TAFI Dashboard to select a
branch and review its daily usage history or monthly usage totals.
Accountants can use the Branch Usage Log in the Accountant Dashboard to review
the same reports by branch. Re-run the updated script to install the
Accountant-authorized reporting functions.

## Attendance period access mode

Run `supabase/attendance_period_access_mode.sql` after
`supabase/attendance_period_controls.sql`. TAFI Admins can then choose weekly
or daily attendance access for each branch in the Period Access section. Daily
periods open for the current day and lock automatically after the day ends.

## Guest cash advance monitoring

Run `supabase/guest_cash_advance.sql` after
`supabase/super_admin_guest_accounts.sql`,
`supabase/branch_employee_contributions.sql`, and
`supabase/tafi_admin_management.sql`. Guest users can review cash advance
balances and weekly repayments by branch and month from the Guest Dashboard.
This view is read-only.

## TAFI Admin cash advance edits

Run the updated `supabase/tafi_admin_management.sql` in the Supabase SQL Editor
to enable editing cash advance amounts and deleting advances from TAFI Admin.
Deleting an advance also removes its associated weekly repayment entries.

## Guest branch payroll

Run `supabase/guest_payroll.sql` after
`supabase/super_admin_guest_accounts.sql`,
`supabase/branch_employee_contributions.sql`,
`supabase/branch_employee_other_deductions.sql`, and
`supabase/tafi_admin_management.sql`. Guest users can review weekly payroll
totals and employee details by branch, month, and payroll period in the Guest
Dashboard. The guest view does not include payroll XLSX downloads.

## Guest sales

Run `supabase/guest_sales_read_only.sql` after
`supabase/super_admin_guest_accounts.sql` and `supabase/tafi_admin_sales.sql`.
Guest users can view each branch's Cash Receipts Journal, deposits, transactions,
discounts, and summaries from the Owner Workspace without access to entry,
update, or target-management actions.

## Guest expense

Run `supabase/guest_expense_read_only.sql` after
`supabase/super_admin_guest_accounts.sql`, `supabase/branch_cdj.sql`,
`supabase/branch_daily_summary_cdj.sql`, `supabase/tafi_cdj.sql`, and
`supabase/accountant_ap_subsidiary_ledger.sql`. Guest users can review Branch
CDJ entries and summaries, the TAFI CDJ, and the AP Subsidiary Ledger from the
Owner Workspace. These views are read-only.
The Guest Overview's Branch Analytics uses the Guest Sales and Expense
read-only RPCs to show sales, expenses, and branch targets.

## Sick leave and emergency leave attendance

Run `supabase/attendance_sick_emergency_leave.sql` after
`supabase/branch_employee_contributions.sql` and
`supabase/tafi_admin_management.sql`. Branch and TAFI Admins can then record
Sick Leave (SL) and Emergency Leave (EL) in Daily Attendance; the statuses
appear with rose and orange colors in attendance records.

## Branch Admin filed employee leave

After `supabase/branch_employee_contributions.sql`,
`supabase/branch_employee_leave_credits.sql`, and
`supabase/tafi_admin_management.sql` are installed, run
`supabase/attendance_sick_emergency_leave.sql` and then
`supabase/branch_employee_filed_leave_requests.sql`. Branch and TAFI Admins can
file leave for active employees in their branch selection with one or more PDF,
JPG, PNG, or WEBP forms (20 MB combined maximum). Filing immediately adds the
selected leave status to Daily Attendance for every date in the request.
Vacation Leave with Pay is limited to Regular employees with enough available
credits; other leave types do not use credits. The new leave rows are locked
from attendance status changes. For an existing installation, rerun the updated
`supabase/branch_employee_filed_leave_requests.sql` script to enable the image
attachment types and install the TAFI Admin edit-leave-type action. Editing a
filed leave updates its attendance status and adjusts paid-leave credit usage.

## Branch Admin employee records

Run `supabase/branch_employee_documents.sql` after
`supabase/branch_management.sql` and `supabase/tafi_employee_documents.sql`.
Branch Admins can upload, view, and download incident reports, investigation
reports, employee contracts, and employee evaluations for employees in their
assigned branch. These records are also visible to TAFI Admins.

## Super Admin employee staff accounts

Run `supabase/super_admin_employee_accounts.sql` after
`supabase/tafi_complete_schema.sql`. The Super Admin Dashboard's Employee staff
section lists employees from every branch and lets the Super Admin create an
employee account, change its login email, or set a replacement password.
Employee names and branch details are read from the existing employee and
branch records; only account credentials are stored in `employee_account`.
Passwords are stored as bcrypt hashes and are never returned to the dashboard.
Employees who forget their password must contact a Super Admin, who can set a
new password for them.

To also create staff accounts that are not linked to an employee record, run
`supabase/super_admin_standalone_employee_accounts.sql` after
`supabase/super_admin_employee_accounts.sql`. The Employee staff section then
supports creating and managing independent accounts with their own name,
email, and hashed password.

For Flutter employee-app authentication, apply
`supabase/employee_app_authentication.sql` after the standalone-account
migration. It adds `employee_app_login`, `employee_app_get_profile`, and
`employee_app_logout`. Login is restricted to employee-linked accounts whose
`employee.employment_status` is `active`; standalone accounts cannot sign in
to employee data. Sessions expire after 12 hours. Password changes and
changes from active to another employment status revoke existing sessions.

After applying the employee feature migrations listed in
`EMPLOYEE_APP_SUPABASE_FLOW_GUIDE.txt`, apply
`supabase/employee_app_data_access.sql`. It adds read-only employee-session
RPCs for the employee's profile, photo, attendance, leave, documents,
contributions, loans, payroll, and reports. Each function validates the
employee session and selects data only for its linked active employee. The
Flutter app must use these RPCs rather than reading private tables or using
admin/guest RPCs. The guide contains the exact migration order, RPC names,
parameters, and Flutter session-handling flow.

For private employee-to-employee direct and group messaging, apply
`supabase/employee_app_messaging.sql` after the employee app data-access
migration. It uses the same validated employee session and exposes secure chat
RPCs without granting direct access to chat tables. See
`EMPLOYEE_MESSAGING_SUPABASE_GUIDE.txt` for the table/column reference, API,
polling flow, and deployment checklist.

To display a chat participant's employee profile photo, apply
`supabase/employee_app_chat_employee_photo.sql` after the messaging migration.
The photo RPC only returns an active employee's photo to another employee who
shares an active conversation with them.

This template provides a minimal setup to get React working in Vite with HMR and some Oxlint rules.

Currently, two official plugins are available:

- [@vitejs/plugin-react](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react) uses [Oxc](https://oxc.rs)
- [@vitejs/plugin-react-swc](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react-swc) uses [SWC](https://swc.rs/)

## React Compiler

The React Compiler is not enabled on this template because of its impact on dev & build performances. To add it, see [this documentation](https://react.dev/learn/react-compiler/installation).

## Expanding the Oxlint configuration

If you are developing a production application, we recommend using TypeScript with type-aware lint rules enabled. Check out the [TS template](https://github.com/vitejs/vite/tree/main/packages/create-vite/template-react-ts) for information on how to integrate TypeScript and Oxlint's TypeScript related rules in your project.
