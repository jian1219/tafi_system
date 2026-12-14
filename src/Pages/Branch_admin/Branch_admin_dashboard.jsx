import { useEffect, useState } from 'react'
import { Link, Navigate, useLocation } from 'react-router-dom'
import {
  CalendarCheck,
  CalendarDays,
  Camera,
  ClipboardList,
  CircleDollarSign,
  ChevronDown,
  Home,
  LogOut,
  MinusCircle,
  Package,
  PlusCircle,
  Receipt,
  Upload,
  Users,
  Wallet
} from 'lucide-react'
import logoImage from '../../images/Tafi logo transparent.png'
import BranchAdminEmployee from './Branch_admin_employee'
import BranchAttendanceMonitoring from './Branch_attendance_monitoring'
import BranchAutomaticFacialAttendance from './Branch_automatic_facial_attendance'
import BranchPayroll from './Branch_Payroll'
import BranchAdminPayslip from './Branch_admin_payslip'
//import BranchReport from './Branch_report'
//import BranchMandatoryContributionEmployee from './Branch_Mandatory_contribution_employee'
import BranchCashAdvance from './Branch_Cash_advance'
import BranchOtherDeduction from './Branch_Other_deduction'
import BranchOtherAdditionPay from './Branch_Other_Addition_pay'
import BranchEmployeeLeaveCredits from './Branch_employee_leave_credits'
import BranchInventory from './Branch_Inventory'
import BranchSalesInventory from './Branch_sales_inventory'
import BranchInventoryLog from './Branch_Inventory_log'
import BranchStockCard from './Branch_Stock_card'
import BranchStockRecord from './Branch_Stock_record'
import BranchRequestStock from './Branch_Request_Stock'
import BranchAdminExpenseCDJ from './Branch_admin_expense_CDJ'
import BranchAdminRefundReplacement from './Branch_admin_refund_replacement'
import BranchOverview from './Branch_Overview'
import BranchCashReceiptsJournal from './Branch_cash_receipts_journal'
import BranchCRJReceiptsUpload from './Branch_crj_receipts_upload'
import BranchDeposit from './Branch_Deposit'
import BranchTransactions from './Branch_transactions'
import BranchAdminDiscounts from './Branch_admin_discounts'
import BranchAdminSummaryCRJ from './Branch_admin_summary_crj'
import { revokeBranchAdminSession } from '../../lib/supabase'
import useSessionStorageState from '../../lib/useSessionStorageState'
import useRoleSessionExpiry from '../../lib/useRoleSessionExpiry'

const employeeNavigationSections = [
  {
    id: 'employee-records',
    label: 'Employee Records',
    items: [
      { name: 'Employee Info', label: 'Employee', component: BranchAdminEmployee, icon: Users }
    ]
  },
  {
    id: 'attendance-leave',
    label: 'Attendance & Leave',
    items: [
      { name: 'Attendance monitoring', label: 'Employee Attendance', component: BranchAttendanceMonitoring, icon: CalendarDays },
      { name: 'Automatic facial attendance', label: 'Automatic Facial Attendance', component: BranchAutomaticFacialAttendance, icon: Camera },
      { name: 'Employee Leave Credits', label: 'Leave Credits', component: BranchEmployeeLeaveCredits, icon: CalendarCheck }
    ]
  }
]

const payrollNavigationSections = [
  {
    id: 'payroll-payslips',
    label: 'Payroll & Payslips',
    items: [
      { name: 'Branch payroll', label: 'Branch Payroll', component: BranchPayroll, icon: Wallet },
      { name: 'Employee Payslips', label: 'Payslips', component: BranchAdminPayslip, icon: Receipt }
    ]
  },
  {
    id: 'pay-adjustments',
    label: 'Pay Adjustments',
    items: [
      { name: 'Others Addition Pay', label: 'Other Addition Pay', component: BranchOtherAdditionPay, icon: PlusCircle },
      { name: 'Others Deduction Pay', label: 'Other Deduction Pay', component: BranchOtherDeduction, icon: MinusCircle },
      { name: 'Cash Advance Pay', label: 'Cash Advance', component: BranchCashAdvance, icon: CircleDollarSign }
    ]
  }
]

const salesNavigationSections = [
  {
    id: 'sales-activity',
    label: 'Sales Activity',
    items: [
      { name: 'Cash Receipts Journal', label: 'Cash Receipts Journal', component: BranchCashReceiptsJournal, icon: Receipt },
      { name: 'CRJ Receipts Upload', label: 'CRJ Receipts Upload', component: BranchCRJReceiptsUpload, icon: Upload },
      { name: 'Deposit', label: 'Deposit', component: BranchDeposit, icon: Wallet },
      { name: 'Branch Transactions', label: 'Transactions', component: BranchTransactions, icon: ClipboardList }
    ]
  },
  {
    id: 'sales-review',
    label: 'Sales Review',
    items: [
      { name: 'Discounts', label: 'Discounts', component: BranchAdminDiscounts, icon: Receipt },
      { name: 'Summary', label: 'Summary', component: BranchAdminSummaryCRJ, icon: ClipboardList }
    ]
  }
]

const inventoryNavigationSections = [
  {
    id: 'inventory',
    label: 'Inventory',
    items: [
      { name: 'Branch Inventory', label: 'Branch Inventory', component: BranchInventory, icon: Package },
      { name: 'Branch Sales Inventory', label: 'Branch Sales Inventory', component: BranchSalesInventory, icon: Package }
    ]
  },
  {
    id: 'stock-records',
    label: 'Stock Records',
    items: [
      { name: 'Daily Inventory Log', label: 'Daily Inventory Log', component: BranchInventoryLog, icon: CalendarDays },
      { name: 'Branch Stock Card', label: 'Branch Stock Card', component: BranchStockCard, icon: ClipboardList },
      { name: 'Branch Stock Record', label: 'Branch Stock Record', component: BranchStockRecord, icon: ClipboardList }
    ]
  },
  {
    id: 'stock-requests',
    label: 'Stock Requests',
    items: [
      { name: 'Request Stock', label: 'Request Stock', component: BranchRequestStock, icon: ClipboardList }
    ]
  }
]

const navigationGroups = [
  {
    id: 'employee-management',
    label: 'Employee Management',
    sections: employeeNavigationSections,
    items: employeeNavigationSections.flatMap((section) => section.items)
  },
  {
    id: 'payroll-finance',
    label: 'Payroll & Finance',
    sections: payrollNavigationSections,
    items: payrollNavigationSections.flatMap((section) => section.items)
  },
   {
    id: 'sales',
    label: 'Sales',
    sections: salesNavigationSections,
    items: salesNavigationSections.flatMap((section) => section.items)
  },
  {
    id: 'expense',
    label: 'Expense',
    items: [
      { name: 'Cash Disbursement Journal', label: 'Cash Disbursement Journal', component: BranchAdminExpenseCDJ, icon: Receipt },
      { name: 'Refund / Replacement', label: 'Refund / Replacement', component: BranchAdminRefundReplacement, icon: ClipboardList }
    ]
  },
  {
    id: 'inventory',
    label: 'Inventory',
    sections: inventoryNavigationSections,
    items: inventoryNavigationSections.flatMap((section) => section.items)
  }
]
const overviewTab = {
  name: 'Overview',
  label: 'Overview',
  component: BranchOverview,
  icon: Home
}
const tabs = [overviewTab, ...navigationGroups.flatMap((group) => group.items)]

export default function BranchAdminDashboard() {
  const location = useLocation()
  const [activeTab, setActiveTab] = useSessionStorageState(
    'tafi-branch-admin-dashboard-page',
    'Overview',
    tabs.map((tab) => tab.name)
  )
  const [expandedGroups, setExpandedGroups] = useState(() => {
    const activeGroup = navigationGroups.find((group) =>
      group.items.some((item) => item.name === activeTab)
    )
    return { [activeGroup?.id ?? 'employee-management']: true }
  })
  const [currentDateTime, setCurrentDateTime] = useState(() => new Date())
  const [branchAdmin] = useState(() => {
    if (location.state?.branchAdmin) return location.state.branchAdmin
    try {
      return JSON.parse(window.sessionStorage.getItem('tafi-branch-admin-session') || 'null')
    } catch {
      return null
    }
  })
  const isSessionActive = useRoleSessionExpiry(
    branchAdmin,
    '/branch-admin-login',
    'tafi-branch-admin-session'
  )
  const branchName = branchAdmin?.branch_name || 'Bansasi Branch'

  const ActiveComponent = tabs.find((tab) => tab.name === activeTab)?.component || BranchAdminEmployee

  const handleSelectTab = (name) => {
    setActiveTab(name)
    const activeGroup = navigationGroups.find((group) =>
      group.items.some((item) => item.name === name)
    )
    if (activeGroup) {
      setExpandedGroups((current) => ({ ...current, [activeGroup.id]: true }))
    }
  }

  const handleLogout = () => {
    try {
      window.sessionStorage.removeItem('tafi-branch-admin-session')
    } catch (error) {
      console.error('Unable to clear the Branch Admin session.', error)
    }

    if (branchAdmin?.session_token) {
      revokeBranchAdminSession(branchAdmin.session_token).then(({ error }) => {
        if (error) console.error('Unable to revoke the Branch Admin session.', error)
      })
    }
  }

  useEffect(() => {
    const timerId = window.setInterval(() => setCurrentDateTime(new Date()), 1000)
    return () => window.clearInterval(timerId)
  }, [])

  const renderNavigationItem = ({ name, label, icon: Icon }) => (
    <button
      key={name}
      type="button"
      className={`tafi-admin-nav-item${activeTab === name ? ' active' : ''}`}
      aria-current={activeTab === name ? 'page' : undefined}
      onClick={() => handleSelectTab(name)}
    >
      <Icon size={19} aria-hidden="true" />
      <span>{label}</span>
    </button>
  )

  if (!isSessionActive) return <Navigate to="/branch-admin-login" replace />

  return (
    <div className="dashboard-page">
      <div className="dashboard-layout">
        <aside className="dashboard-sidebar">
          <div className="dashboard-brand">
            <img src={logoImage} alt="Triton ACCE Food Inc. logo" />
          </div>

          <p className="tafi-admin-nav-label">Workspace</p>
          <nav className="tafi-admin-nav" aria-label="Dashboard sections">
            <button
              type="button"
              className={`tafi-admin-nav-item${activeTab === overviewTab.name ? ' active' : ''}`}
              aria-current={activeTab === overviewTab.name ? 'page' : undefined}
              onClick={() => setActiveTab(overviewTab.name)}
            >
              <Home size={19} aria-hidden="true" />
              <span>{overviewTab.label}</span>
            </button>
            {navigationGroups.map((group) => {
              const isExpanded = Boolean(expandedGroups[group.id])
              const containsActivePage = group.items.some((item) => item.name === activeTab)
              const groupItemsId = `branch-admin-nav-group-${group.id}`
              return (
                <div className="tafi-admin-nav-group" key={group.id}>
                  <button
                    type="button"
                    className={`tafi-admin-nav-group-toggle${containsActivePage ? ' has-active' : ''}`}
                    aria-expanded={isExpanded}
                    aria-controls={groupItemsId}
                    onClick={() => setExpandedGroups((current) => ({
                      ...current,
                      [group.id]: !current[group.id]
                    }))}
                  >
                    <span>{group.label}</span>
                    <ChevronDown size={16} aria-hidden="true" />
                  </button>
                  <div
                    className="tafi-admin-nav-group-items"
                    id={groupItemsId}
                    role="group"
                    aria-label={group.label}
                    hidden={!isExpanded}
                  >
                    {group.sections
                      ? group.sections.map((section) => (
                        <div className="tafi-admin-nav-subsection" key={section.id}>
                          <span className="tafi-admin-nav-subsection-label">{section.label}</span>
                          {section.items.map(renderNavigationItem)}
                        </div>
                      ))
                      : group.items.map(renderNavigationItem)}
                  </div>
                </div>
              )
            })}
          </nav>
          <p className="branch-admin-help-note">
            If you have a concern or run into a problem with the system, please tell <strong>Ian G.</strong> 
          </p>
        </aside>

        <main className="dashboard-main">
          <div className="dashboard-header">
            <h2>Branch Admin Dashboard</h2>
            <div className="dashboard-header-meta">
              <div className="dashboard-clock" aria-label="Current local date and time">
                <span>{currentDateTime.toLocaleDateString(undefined, { weekday: 'short', year: 'numeric', month: 'short', day: 'numeric' })}</span>
                <strong>{currentDateTime.toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' })}</strong>
              </div>
              <div className="user-chip">
                {branchAdmin?.admin_name || 'Branch Admin'}
                {branchAdmin?.branch_name && <small>{branchAdmin.branch_name}</small>}
              </div>
              <Link to="/" className="dashboard-signout" onClick={handleLogout}>
                <LogOut size={17} aria-hidden="true" />
                Logout
              </Link>
            </div>
          </div>

          <div className="tab-content">
            <ActiveComponent
              branchName={branchName}
              branchAdmin={branchAdmin}
              canDeleteEntries={activeTab === 'Cash Receipts Journal'}
              canDeleteTransactions={activeTab === 'Branch Transactions'}
            />
          </div>
        </main>
      </div>
    </div>
  )
}
