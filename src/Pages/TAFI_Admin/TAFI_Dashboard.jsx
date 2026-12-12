import { lazy, Suspense, useEffect, useState } from 'react'
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom'
import { CalendarDays, Camera, ChevronDown, CircleDollarSign, ClipboardList, Compass, Home, LogOut, MinusCircle, Package, PlusCircle, Receipt, ShieldCheck, Trophy, Users, Wallet } from 'lucide-react'
import {
	listTafiAdminStockInScans,
	listTafiAdminStockInventory,
	listTafiAdminPendingStockRequestBranches,
	revokeTafiAdminSession
} from '../../lib/supabase'
import useSessionStorageState from '../../lib/useSessionStorageState'
import useRoleSessionExpiry from '../../lib/useRoleSessionExpiry'
import TafiEmployee from './TAFI_Employee'
import TafiEmployeeContributions from './TAFI_Employee_Contributions'
import TafiEmployeeAttendance from './TAFI_Employee_Attendance'
import TafiLeaveCredits from './TAFI_Leave_Credits'
import TafiBranchPayroll from './TAFI_Branch_Payroll'
import TafiOverview from './TAFI_Overview'
const TafiOtherAdditionPay = lazy(() => import('./TAFI_Other_Addition_Pay'))
const TafiOtherDeductionPay = lazy(() => import('./TAFI_Other_Deduction_Pay'))
const TafiCashAdvance = lazy(() => import('./TAFI_Cash_Advance'))
const TafiRankings = lazy(() => import('./TAFI_Rankings'))
const TafiInventory = lazy(() => import('./TAFI_Inventory'))
const TafiStockInventory = lazy(() => import('./TAFI_Stock_Inventory'))
const TafiBranchInventoryStock = lazy(() => import('./TAFI_branch_inventory_stock'))
const TafiRequestStockOrder = lazy(() => import('./TAFI_Request_Stock_Order'))
const TafiPurchaseOrder = lazy(() => import('./TAFI_Purchase_Order'))
const TafiInventoryLog = lazy(() => import('./TAFI_Inventory_log'))
const TafiBranchCDJ = lazy(() => import('./TAFI_Branch_cdj'))
const TafiTafiCDJ = lazy(() => import('./TAFI_TAFI_cdj'))
const TafiAPSubsidiaryLedger = lazy(() => import('./TAFI_AP_Subsidiary_Ledger'))
const TafiSales = lazy(() => import('./TAFI_Sales'))
const TafiConnectEmployeeAccount = lazy(() => import('./TAFI_Connect_Employee_Account'))
const TafiConnect = lazy(() => import('./TAFI_Connect'))
const TafiBranchInventoryChecking = lazy(() => import('./TAFI_Branch_Inventory_Checking'))
const TafiPayslip = lazy(() => import('./TAFI_Payslip'))
const TafiAutomaticFacialAttendance = lazy(() => import('./TAFI_Automatic_Facial_Attendance'))
import logoImage from '../../images/Tafi logo transparent.png'

const legacyTafiConnectPageIds = ['connect-discovery', 'announcements', 'connect-posts']

function getInitialDashboardPage() {
	try {
		const savedPage = window.sessionStorage.getItem('tafi-admin-dashboard-page')
		return legacyTafiConnectPageIds.includes(savedPage) ? 'tafi-connect' : 'overview'
	} catch (error) {
		console.error('Unable to read the saved TAFI Admin dashboard page.', error)
		return 'overview'
	}
}

const employeeNavigationSections = [
	{
		id: 'employee-records',
		label: 'Employee Records',
		items: [
			{ id: 'employees', label: 'Employee', icon: Users },
			{ id: 'rankings', label: 'Employee Rankings', icon: Trophy }
		]
	},
	{
		id: 'attendance-leave',
		label: 'Attendance & Leave',
		items: [
			{ id: 'attendance', label: 'Employee Attendance', icon: CalendarDays },
			{ id: 'automatic-facial-attendance', label: 'Automatic Facial Attendance', icon: Camera },
			{ id: 'leave-credits', label: 'Leave Credits', icon: PlusCircle }
		]
	}
]

const payrollFinanceNavigationSections = [
	{
		id: 'payroll-payslips',
		label: 'Payroll & Payslips',
		items: [
			{ id: 'payroll', label: 'Branch Payroll', icon: Wallet },
			{ id: 'payslips', label: 'Payslips', icon: Receipt }
		]
	},
	{
		id: 'pay-adjustments',
		label: 'Pay Adjustments',
		items: [
			{ id: 'other-additions', label: 'Other Addition Pay', icon: PlusCircle },
			{ id: 'other-deductions', label: 'Other Deduction Pay', icon: MinusCircle }
		]
	},
	{
		id: 'contributions-advances',
		label: 'Contributions & Advances',
		items: [
			{ id: 'contributions', label: 'Mandatory Contributions', icon: CircleDollarSign },
			{ id: 'cash-advance', label: 'Cash Advance', icon: CircleDollarSign }
		]
	}
]

const inventoryNavigationSections = [
	{
		id: 'inventory-control',
		label: 'Inventory Control',
		items: [
			{ id: 'inventory', label: 'Inventory Information', icon: Package },
			{ id: 'stock-inventory', label: 'TAFI Stock Inventory', icon: Package }
		]
	},
	{
		id: 'branch-operations',
		label: 'Branch Operations',
		items: [
			{ id: 'branch-inventory-stock', label: 'Branch Inventory Stock', icon: Package },
			{ id: 'stock-requests', label: 'Branch Stock Requests', icon: ClipboardList }
		]
	},
	{
		id: 'orders-reports',
		label: 'Orders & Reports',
		items: [
			{ id: 'purchase-order', label: 'Purchase Order', icon: ClipboardList },
			{ id: 'inventory-log', label: 'Branch Usage Log', icon: ClipboardList }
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
		sections: payrollFinanceNavigationSections,
		items: payrollFinanceNavigationSections.flatMap((section) => section.items)
	},
	{
		id: 'sales',
		label: 'Sales',
		items: [
			{ id: 'sales-crj', label: 'Cash Receipts Journal', icon: Receipt },
			{ id: 'sales-deposit', label: 'Deposit', icon: Wallet },
			{ id: 'sales-transactions', label: 'Transactions', icon: ClipboardList },
			{ id: 'sales-discounts', label: 'Discounts', icon: Receipt },
			{ id: 'sales-summary', label: 'Summary', icon: ClipboardList }
		]
	},
	{
		id: 'expense',
		label: 'Expense',
		items: [
			{ id: 'branch-cdj', label: 'Branch CDJ', icon: Receipt },
			{ id: 'tafi-cdj', label: 'TAFI CDJ', icon: Receipt },
			{ id: 'ap-subsidiary-ledger', label: 'AP Subsidiary Ledger', icon: Receipt }
		]
	},
	{
		id: 'inventory',
		label: 'Inventory',
		sections: inventoryNavigationSections,
		items: inventoryNavigationSections.flatMap((section) => section.items)
	},
	{
		id: 'tafi-connect-tools',
		label: 'TAFI Connect tools',
		items: [
			{ id: 'employee-accounts', label: 'Employee Account', icon: Users },
			{ id: 'branch-inventory-checking', label: 'Branch Inventory Checking', icon: Package }
		]
	}
]
const overviewNavigationItem = { id: 'overview', label: 'Overview', icon: Home }
const tafiConnectNavigationItem = { id: 'tafi-connect', label: 'TAFI Connect', icon: Compass }
const navigationItems = [
	overviewNavigationItem,
	tafiConnectNavigationItem,
	...navigationGroups.flatMap((group) => group.items)
]

export default function TafiDashboard() {
	const location = useLocation()
	const navigate = useNavigate()
	const tafiAdmin = location.state?.tafiAdmin
	const sessionToken = tafiAdmin?.session_token
	const isSessionActive = useRoleSessionExpiry(tafiAdmin, '/tafi-admin-login')
	const [activePage, setActivePage] = useSessionStorageState(
		'tafi-admin-dashboard-page',
		getInitialDashboardPage(),
		navigationItems.map((item) => item.id)
	)
	const [selectedSalesBranchId, setSelectedSalesBranchId] = useState('')
	const [expandedGroups, setExpandedGroups] = useState(() => {
		const activeGroup = navigationGroups.find((group) =>
			group.items.some((item) => item.id === activePage)
		)
		return { [activeGroup?.id ?? 'employee-management']: true }
	})
	const [signOutError, setSignOutError] = useState('')
	const [noAvailableStockCount, setNoAvailableStockCount] = useState(null)
	const [isLoadingNoAvailableStockCount, setIsLoadingNoAvailableStockCount] = useState(true)
	const [noAvailableStockCountError, setNoAvailableStockCountError] = useState('')
	const [noPriceBarcodeCount, setNoPriceBarcodeCount] = useState(null)
	const [isLoadingNoPriceBarcodeCount, setIsLoadingNoPriceBarcodeCount] = useState(true)
	const [noPriceBarcodeCountError, setNoPriceBarcodeCountError] = useState('')
	const [pendingStockRequestBranches, setPendingStockRequestBranches] = useState([])
	const [isLoadingPendingStockRequests, setIsLoadingPendingStockRequests] = useState(true)
	const [pendingStockRequestsError, setPendingStockRequestsError] = useState('')

	useEffect(() => {
		if (activePage !== 'overview' || !sessionToken) return undefined

		let isCurrent = true
		const loadOverviewData = async () => {
			setIsLoadingNoAvailableStockCount(true)
			setNoAvailableStockCountError('')
			setIsLoadingNoPriceBarcodeCount(true)
			setNoPriceBarcodeCountError('')
			setIsLoadingPendingStockRequests(true)
			setPendingStockRequestsError('')
			const [stockResult, barcodeResult, requestResult] = await Promise.all([
				listTafiAdminStockInventory(sessionToken),
				listTafiAdminStockInScans(sessionToken),
				listTafiAdminPendingStockRequestBranches(sessionToken)
			])
			if (!isCurrent) return

			setIsLoadingNoAvailableStockCount(false)
			setIsLoadingNoPriceBarcodeCount(false)
			setIsLoadingPendingStockRequests(false)
			if (stockResult.error) {
				setNoAvailableStockCount(null)
				setNoAvailableStockCountError(stockResult.error.message)
			} else {
				setNoAvailableStockCount(
					(stockResult.data ?? []).filter((item) => Number(item.available) === 0).length
				)
			}

			if (barcodeResult.error) {
				setNoPriceBarcodeCount(null)
				setNoPriceBarcodeCountError(barcodeResult.error.message)
			} else {
				setNoPriceBarcodeCount(
					(barcodeResult.data ?? []).filter((item) => (
						item.price === null || item.price === undefined || item.price === ''
					)).length
				)
			}

			if (requestResult.error) {
				setPendingStockRequestBranches([])
				setPendingStockRequestsError(requestResult.error.message)
			} else {
				setPendingStockRequestBranches(requestResult.data ?? [])
			}
		}

		void loadOverviewData()
		return () => {
			isCurrent = false
		}
	}, [activePage, sessionToken])

	const navigateToPage = (id) => {
		setActivePage(id)
		const activeGroup = navigationGroups.find((group) =>
			group.items.some((item) => item.id === id)
		)
		if (activeGroup) {
			setExpandedGroups((current) => ({ ...current, [activeGroup.id]: true }))
		}
	}

	if (!isSessionActive) return <Navigate to="/tafi-admin-login" replace />

	const handleSignOut = async (event) => {
		event.preventDefault()
		const { error } = await revokeTafiAdminSession(tafiAdmin.session_token)
		if (error) {
			setSignOutError(error.message)
			return
		}
		navigate('/')
	}

	const renderNavigationItem = ({ id, label, icon: Icon }) => (
		<button
			key={id}
			type="button"
			className={`tafi-admin-nav-item${activePage === id ? ' active' : ''}`}
			aria-current={activePage === id ? 'page' : undefined}
			onClick={() => navigateToPage(id)}
		>
			<Icon size={19} aria-hidden="true" />
			<span>{label}</span>
		</button>
	)

	return (
		<div className="tafi-admin-layout">
			<aside className="tafi-admin-sidebar">
				<div className="tafi-admin-sidebar-brand">
					<img src={logoImage} alt="Triton ACCE Food Inc. logo" />
					<div>
						<strong>TAFI Admin</strong>
						<span>System administration</span>
					</div>
				</div>

				<p className="tafi-admin-nav-label">Workspace</p>
				<nav className="tafi-admin-nav" aria-label="Dashboard sections">
					<button
						type="button"
						className={`tafi-admin-nav-item${activePage === overviewNavigationItem.id ? ' active' : ''}`}
						aria-current={activePage === overviewNavigationItem.id ? 'page' : undefined}
						onClick={() => navigateToPage(overviewNavigationItem.id)}
					>
						<Home size={19} aria-hidden="true" />
						<span>{overviewNavigationItem.label}</span>
					</button>
					<button
						type="button"
						className={`tafi-admin-nav-item${activePage === tafiConnectNavigationItem.id ? ' active' : ''}`}
						aria-current={activePage === tafiConnectNavigationItem.id ? 'page' : undefined}
						onClick={() => navigateToPage(tafiConnectNavigationItem.id)}
					>
						<Compass size={19} aria-hidden="true" />
						<span>{tafiConnectNavigationItem.label}</span>
					</button>
					{navigationGroups.map((group) => {
						const isExpanded = Boolean(expandedGroups[group.id])
						const containsActivePage = group.items.some((item) => item.id === activePage)
						const groupItemsId = `tafi-admin-nav-group-${group.id}`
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

				<div className="tafi-admin-sidebar-footer">
					<span>{tafiAdmin.admin_name}</span>
					<Link to="/" className="tafi-admin-signout" onClick={handleSignOut}>
						<LogOut size={17} aria-hidden="true" />
						Sign out
					</Link>
					{signOutError && <span role="alert">{signOutError}</span>}
				</div>
			</aside>

			<main className="tafi-admin-main">
				<header className="tafi-admin-page-header">
					<div>
						<p className="eyebrow">TAFI Admin workspace</p>
						<h1>{navigationItems.find((item) => item.id === activePage)?.label}</h1>
					</div>
					<div className="tafi-admin-account">
						<ShieldCheck size={18} aria-hidden="true" />
						<span>{tafiAdmin.admin_email}</span>
					</div>
				</header>

				<section className="tafi-admin-content" aria-live="polite">
					{activePage === 'overview'
						? (
							<TafiOverview
								sessionToken={sessionToken}
								noAvailableStockCount={noAvailableStockCount}
								isLoadingNoAvailableStockCount={isLoadingNoAvailableStockCount}
								noAvailableStockCountError={noAvailableStockCountError}
								noPriceBarcodeCount={noPriceBarcodeCount}
								isLoadingNoPriceBarcodeCount={isLoadingNoPriceBarcodeCount}
								noPriceBarcodeCountError={noPriceBarcodeCountError}
								pendingStockRequestBranches={pendingStockRequestBranches}
								isLoadingPendingStockRequests={isLoadingPendingStockRequests}
								pendingStockRequestsError={pendingStockRequestsError}
							/>
						)
						: activePage === 'employees'
						? <TafiEmployee sessionToken={tafiAdmin.session_token} />
						: activePage === 'tafi-connect'
							? (
								<Suspense fallback={<p className="other-deduction-message" role="status">Loading TAFI Connect…</p>}>
									<TafiConnect sessionToken={tafiAdmin.session_token} />
								</Suspense>
							)
						: activePage === 'employee-accounts'
							? (
								<Suspense fallback={<p className="other-deduction-message" role="status">Loading employee accounts…</p>}>
									<TafiConnectEmployeeAccount sessionToken={tafiAdmin.session_token} />
								</Suspense>
							)
						: activePage === 'branch-inventory-checking'
							? (
								<Suspense fallback={<p className="other-deduction-message" role="status">Loading Branch Inventory Checking…</p>}>
									<TafiBranchInventoryChecking sessionToken={tafiAdmin.session_token} />
								</Suspense>
							)
						: activePage === 'attendance'
							? <TafiEmployeeAttendance sessionToken={tafiAdmin.session_token} />
						: activePage === 'automatic-facial-attendance'
							? (
								<Suspense fallback={<p className="other-deduction-message" role="status">Loading facial attendance…</p>}>
									<TafiAutomaticFacialAttendance sessionToken={tafiAdmin.session_token} />
								</Suspense>
							)
							: activePage === 'rankings'
								? (
									<Suspense fallback={<p className="other-deduction-message" role="status">Loading employee rankings…</p>}>
										<TafiRankings sessionToken={tafiAdmin.session_token} />
									</Suspense>
								)
							: activePage === 'leave-credits'
								? <TafiLeaveCredits sessionToken={tafiAdmin.session_token} />
								: activePage === 'contributions'
									? <TafiEmployeeContributions sessionToken={tafiAdmin.session_token} />
								: activePage === 'inventory'
								? (
								<Suspense fallback={<p className="other-deduction-message" role="status">Loading inventory tools…</p>}>
									<TafiInventory sessionToken={tafiAdmin.session_token} />
								</Suspense>
								)
								: activePage === 'stock-inventory'
									? (
										<Suspense fallback={<p className="other-deduction-message" role="status">Loading stock inventory...</p>}>
											<TafiStockInventory sessionToken={tafiAdmin.session_token} />
										</Suspense>
									)
								: activePage === 'branch-inventory-stock'
									? (
										<Suspense fallback={<p className="other-deduction-message" role="status">Loading branch inventory stock...</p>}>
											<TafiBranchInventoryStock sessionToken={tafiAdmin.session_token} />
										</Suspense>
									)
								: activePage === 'stock-requests'
										? (
											<Suspense fallback={<p className="other-deduction-message" role="status">Loading stock requests...</p>}>
												<TafiRequestStockOrder sessionToken={tafiAdmin.session_token} />
											</Suspense>
										)
										: activePage === 'purchase-order'
											? (
												<Suspense fallback={<p className="other-deduction-message" role="status">Loading Purchase Order...</p>}>
													<TafiPurchaseOrder sessionToken={tafiAdmin.session_token} />
												</Suspense>
											)
										: activePage === 'inventory-log'
											? (
												<Suspense fallback={<p className="other-deduction-message" role="status">Loading branch usage log...</p>}>
													<TafiInventoryLog sessionToken={tafiAdmin.session_token} />
												</Suspense>
											)
								: activePage === 'branch-cdj'
									? (
										<Suspense fallback={<p className="cash-advance-message" role="status">Loading Branch CDJ...</p>}>
											<TafiBranchCDJ sessionToken={tafiAdmin.session_token} />
										</Suspense>
									)
								: activePage === 'tafi-cdj'
									? (
										<Suspense fallback={<p className="cash-advance-message" role="status">Loading TAFI CDJ...</p>}>
											<TafiTafiCDJ sessionToken={tafiAdmin.session_token} />
										</Suspense>
									)
								: activePage === 'ap-subsidiary-ledger'
									? (
										<Suspense fallback={<p className="cash-advance-message" role="status">Loading AP Subsidiary Ledger...</p>}>
											<TafiAPSubsidiaryLedger sessionToken={tafiAdmin.session_token} />
										</Suspense>
									)
								: ['sales-crj', 'sales-deposit', 'sales-transactions', 'sales-discounts', 'sales-summary'].includes(activePage)
									? (
										<Suspense fallback={<p className="cash-advance-message" role="status">Loading Sales tools...</p>}>
											<TafiSales
												sessionToken={tafiAdmin.session_token}
												section={activePage}
												selectedBranchId={selectedSalesBranchId}
												onSelectedBranchChange={setSelectedSalesBranchId}
											/>
										</Suspense>
									)
								: activePage === 'other-additions'
									? (
										<Suspense fallback={<p className="other-deduction-message" role="status">Loading payroll addition tools…</p>}>
											<TafiOtherAdditionPay sessionToken={tafiAdmin.session_token} />
										</Suspense>
										)
										: activePage === 'other-deductions'
											? (
											<Suspense fallback={<p className="other-deduction-message" role="status">Loading payroll deduction tools…</p>}>
												<TafiOtherDeductionPay sessionToken={tafiAdmin.session_token} />
											</Suspense>
											)
											: activePage === 'cash-advance'
												? (
												<Suspense fallback={<p className="cash-advance-message" role="status">Loading cash advance tools…</p>}>
													<TafiCashAdvance sessionToken={tafiAdmin.session_token} />
												</Suspense>
												)
												: activePage === 'payslips'
													? (
														<Suspense fallback={<p className="other-deduction-message" role="status">Loading payslips…</p>}>
															<TafiPayslip sessionToken={tafiAdmin.session_token} />
														</Suspense>
													)
													: <TafiBranchPayroll sessionToken={tafiAdmin.session_token} />}
				</section>
			</main>
		</div>
	)
}
