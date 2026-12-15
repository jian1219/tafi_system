import { useState } from 'react'
import { Link, useLocation } from 'react-router-dom'
import { Building2, Calculator, Crown, Download, LogOut, Plus, ShieldCheck, UserRound, Users } from 'lucide-react'
import { createAccountant, createBranchWithAdmin, createGuestAccount, createSuperAdminStandaloneEmployeeAccount, createTafiAdmin, listAccountants, listGuestAccounts, listSuperAdminBranches, listSuperAdminEmployeeStaff, listSuperAdminStandaloneEmployeeAccounts, listTafiAdmins, saveSuperAdminEmployeeAccount, saveSuperAdminStandaloneEmployeeAccount } from '../../lib/supabase'
import useSessionStorageState from '../../lib/useSessionStorageState'
import logoImage from '../../images/Tafi logo transparent.png'
import DownloadData from './Download_date'

const managementSections = [
	{
		id: 'branch-admins',
		label: 'Branch Administrator',
		description: 'Create branches and manage their Branch Admin accounts.',
		countLabel: 'branches',
		icon: Building2
	},
	{
		id: 'accountants',
		label: 'TAFI Accountant',
		description: 'Create and review TAFI Accountant accounts.',
		countLabel: 'accounts',
		icon: Calculator
	},
	{
		id: 'tafi-admins',
		label: 'TAFI Admin',
		description: 'Create and review TAFI Admin accounts.',
		countLabel: 'accounts',
		icon: ShieldCheck
	},
	{
		id: 'employee-staff',
		label: 'Employee staff',
		description: 'Manage employee-linked and independent staff accounts.',
		countLabel: 'accounts',
		icon: Users
	},
	{
		id: 'guest-accounts',
		label: 'Guest Account',
		description: 'Create and review Guest account records. Guest sign-in is not enabled.',
		countLabel: 'accounts',
		icon: UserRound
	},
	{
		id: 'download-data',
		label: 'Download data',
		description: 'Export employee information and monthly payroll, finance, sales, expense, and inventory data.',
		countLabel: 'Excel workbook',
		icon: Download
	}
]

const employmentStatusLabels = {
	active: 'Active',
	resign: 'Resigned',
	awol: 'AWOL',
	terminated: 'Terminated',
	suspended: 'Suspended',
	inactive: 'Inactive'
}

export default function SuperAdminDashboard() {
	const location = useLocation()
	const [superAdminEmail, setSuperAdminEmail] = useState(location.state?.email ?? '')
	const [superAdminPassword, setSuperAdminPassword] = useState('')
	const [activeSection, setActiveSection] = useSessionStorageState(
		'tafi-super-admin-dashboard-section',
		'branch-admins',
		managementSections.map((section) => section.id)
	)
	const [branches, setBranches] = useState([])
	const [isAuthorized, setIsAuthorized] = useState(false)
	const [isLoading, setIsLoading] = useState(false)
	const [notice, setNotice] = useState('')
	const [noticeType, setNoticeType] = useState('')
	const [branchName, setBranchName] = useState('')
	const [branchLocation, setBranchLocation] = useState('')
	const [adminName, setAdminName] = useState('')
	const [adminEmail, setAdminEmail] = useState('')
	const [adminPassword, setAdminPassword] = useState('')
	const [tafiAdmins, setTafiAdmins] = useState([])
	const [tafiAdminName, setTafiAdminName] = useState('')
	const [tafiAdminEmail, setTafiAdminEmail] = useState('')
	const [tafiAdminPassword, setTafiAdminPassword] = useState('')
	const [accountants, setAccountants] = useState([])
	const [accountantName, setAccountantName] = useState('')
	const [accountantEmail, setAccountantEmail] = useState('')
	const [accountantPassword, setAccountantPassword] = useState('')
	const [guestAccounts, setGuestAccounts] = useState([])
	const [guestName, setGuestName] = useState('')
	const [guestEmail, setGuestEmail] = useState('')
	const [guestPassword, setGuestPassword] = useState('')
	const [employeeStaff, setEmployeeStaff] = useState([])
	const [employeeAccountDrafts, setEmployeeAccountDrafts] = useState({})
	const [standaloneEmployeeAccounts, setStandaloneEmployeeAccounts] = useState([])
	const [standaloneAccountDrafts, setStandaloneAccountDrafts] = useState({})
	const [standaloneAccountName, setStandaloneAccountName] = useState('')
	const [standaloneAccountEmail, setStandaloneAccountEmail] = useState('')
	const [standaloneAccountPassword, setStandaloneAccountPassword] = useState('')

	const loadBranches = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { data, error } = await listSuperAdminBranches(superAdminEmail, superAdminPassword)
		const [
			adminsResult,
			accountantsResult,
			guestAccountsResult,
			employeeStaffResult,
			standaloneAccountsResult
		] = error
			? [{ data: null }, { data: null }, { data: null }, { data: null }, { data: null }]
			: await Promise.all([
				listTafiAdmins(superAdminEmail, superAdminPassword),
				listAccountants(superAdminEmail, superAdminPassword),
				listGuestAccounts(superAdminEmail, superAdminPassword),
				listSuperAdminEmployeeStaff(superAdminEmail, superAdminPassword),
				listSuperAdminStandaloneEmployeeAccounts(superAdminEmail, superAdminPassword)
			])
		setIsLoading(false)

		if (error) {
			setIsAuthorized(false)
			setBranches([])
			setTafiAdmins([])
			setAccountants([])
			setGuestAccounts([])
			setEmployeeStaff([])
			setEmployeeAccountDrafts({})
			setStandaloneEmployeeAccounts([])
			setStandaloneAccountDrafts({})
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		setIsAuthorized(true)
		setBranches(data ?? [])
		setTafiAdmins(adminsResult.data ?? [])
		setAccountants(accountantsResult.data ?? [])
		setGuestAccounts(guestAccountsResult.data ?? [])
		const loadedEmployeeStaff = employeeStaffResult.data ?? []
		setEmployeeStaff(loadedEmployeeStaff)
		setEmployeeAccountDrafts(Object.fromEntries(loadedEmployeeStaff.map((employee) => [
			employee.employee_id,
			{ accountEmail: employee.account_email ?? '', newPassword: '' }
		])))
		const loadedStandaloneAccounts = standaloneAccountsResult.data ?? []
		setStandaloneEmployeeAccounts(loadedStandaloneAccounts)
		setStandaloneAccountDrafts(Object.fromEntries(loadedStandaloneAccounts.map((account) => [
			account.account_id,
			{
				accountName: account.account_name ?? '',
				accountEmail: account.account_email ?? '',
				newPassword: ''
			}
		])))
		const accountError = adminsResult.error
			|| accountantsResult.error
			|| guestAccountsResult.error
			|| employeeStaffResult.error
			|| standaloneAccountsResult.error
		setNotice(accountError
			? `Super Admin verified, but account lists could not be loaded: ${accountError.message}`
			: 'Super Admin verified. Management is unlocked for this page session.')
		setNoticeType(accountError ? 'error' : 'success')
	}

	const addBranch = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { error } = await createBranchWithAdmin({
			superAdminEmail,
			superAdminPassword,
			branchName,
			branchLocation,
			adminName,
			adminEmail,
			adminPassword
		})

		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const { data, error: refreshError } = await listSuperAdminBranches(superAdminEmail, superAdminPassword)
		setIsLoading(false)
		if (!refreshError) setBranches(data ?? [])
		setBranchName('')
		setBranchLocation('')
		setAdminName('')
		setAdminEmail('')
		setAdminPassword('')
		setNotice(refreshError
			? 'Branch and Branch Admin were created. Reload the branch list to view them.'
			: 'Branch and Branch Admin created successfully.')
		setNoticeType('success')
	}

	const addTafiAdmin = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { error } = await createTafiAdmin({
			superAdminEmail,
			superAdminPassword,
			adminName: tafiAdminName,
			adminEmail: tafiAdminEmail,
			adminPassword: tafiAdminPassword
		})

		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const { data, error: refreshError } = await listTafiAdmins(superAdminEmail, superAdminPassword)
		setIsLoading(false)
		if (!refreshError) setTafiAdmins(data ?? [])
		setTafiAdminName('')
		setTafiAdminEmail('')
		setTafiAdminPassword('')
		setNotice('TAFI Admin account created successfully.')
		setNoticeType('success')
	}

	const addAccountant = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { error } = await createAccountant({
			superAdminEmail,
			superAdminPassword,
			accountantName,
			accountantEmail,
			accountantPassword
		})

		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const { data, error: refreshError } = await listAccountants(superAdminEmail, superAdminPassword)
		setIsLoading(false)
		if (!refreshError) setAccountants(data ?? [])
		setAccountantName('')
		setAccountantEmail('')
		setAccountantPassword('')
		setNotice(refreshError
			? 'Accountant account created. Reload the account list to view it.'
			: 'TAFI Accountant account created successfully.')
		setNoticeType('success')
	}

	const addGuestAccount = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { error } = await createGuestAccount({
			superAdminEmail,
			superAdminPassword,
			guestName,
			guestEmail,
			guestPassword
		})

		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const { data, error: refreshError } = await listGuestAccounts(superAdminEmail, superAdminPassword)
		setIsLoading(false)
		if (!refreshError) setGuestAccounts(data ?? [])
		setGuestName('')
		setGuestEmail('')
		setGuestPassword('')
		setNotice(refreshError
			? `Guest account created, but the list could not be refreshed: ${refreshError.message}`
			: 'Guest account created successfully.')
		setNoticeType(refreshError ? 'error' : 'success')
	}

	const updateEmployeeAccountDraft = (employeeId, field, value) => {
		setEmployeeAccountDrafts((current) => ({
			...current,
			[employeeId]: {
				accountEmail: current[employeeId]?.accountEmail ?? '',
				newPassword: current[employeeId]?.newPassword ?? '',
				[field]: value
			}
		}))
	}

	const saveEmployeeAccount = async (event, employee) => {
		event.preventDefault()
		const draft = employeeAccountDrafts[employee.employee_id] ?? {
			accountEmail: employee.account_email ?? '',
			newPassword: ''
		}
		setIsLoading(true)
		setNotice('')
		const { error } = await saveSuperAdminEmployeeAccount({
			superAdminEmail,
			superAdminPassword,
			employeeId: employee.employee_id,
			accountEmail: draft.accountEmail,
			newPassword: draft.newPassword
		})

		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const { data, error: refreshError } = await listSuperAdminEmployeeStaff(
			superAdminEmail,
			superAdminPassword
		)
		setIsLoading(false)
		if (refreshError) {
			setNotice(`Employee account saved, but the list could not be refreshed: ${refreshError.message}`)
			setNoticeType('error')
			return
		}

		const loadedEmployeeStaff = data ?? []
		setEmployeeStaff(loadedEmployeeStaff)
		setEmployeeAccountDrafts(Object.fromEntries(loadedEmployeeStaff.map((staffMember) => [
			staffMember.employee_id,
			{ accountEmail: staffMember.account_email ?? '', newPassword: '' }
		])))
		setNotice(employee.account_id
			? draft.newPassword
				? `Account email and password updated for ${employee.employee_name}.`
				: `Account email updated for ${employee.employee_name}.`
			: `Employee account created for ${employee.employee_name}.`)
		setNoticeType('success')
	}

	const refreshStandaloneEmployeeAccounts = async () => {
		const { data, error } = await listSuperAdminStandaloneEmployeeAccounts(
			superAdminEmail,
			superAdminPassword
		)
		if (error) return error

		const loadedAccounts = data ?? []
		setStandaloneEmployeeAccounts(loadedAccounts)
		setStandaloneAccountDrafts(Object.fromEntries(loadedAccounts.map((account) => [
			account.account_id,
			{
				accountName: account.account_name ?? '',
				accountEmail: account.account_email ?? '',
				newPassword: ''
			}
		])))
		return null
	}

	const updateStandaloneAccountDraft = (accountId, field, value) => {
		setStandaloneAccountDrafts((current) => ({
			...current,
			[accountId]: {
				accountName: current[accountId]?.accountName ?? '',
				accountEmail: current[accountId]?.accountEmail ?? '',
				newPassword: current[accountId]?.newPassword ?? '',
				[field]: value
			}
		}))
	}

	const createStandaloneEmployeeAccount = async (event) => {
		event.preventDefault()
		setIsLoading(true)
		setNotice('')
		const { error } = await createSuperAdminStandaloneEmployeeAccount({
			superAdminEmail,
			superAdminPassword,
			accountName: standaloneAccountName,
			accountEmail: standaloneAccountEmail,
			accountPassword: standaloneAccountPassword
		})
		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		setStandaloneAccountName('')
		setStandaloneAccountEmail('')
		setStandaloneAccountPassword('')
		const refreshError = await refreshStandaloneEmployeeAccounts()
		setIsLoading(false)
		setNotice(refreshError
			? `Standalone account created, but the list could not be refreshed: ${refreshError.message}`
			: 'Standalone employee staff account created successfully.')
		setNoticeType(refreshError ? 'error' : 'success')
	}

	const saveStandaloneEmployeeAccount = async (event, account) => {
		event.preventDefault()
		const draft = standaloneAccountDrafts[account.account_id] ?? {
			accountName: account.account_name,
			accountEmail: account.account_email,
			newPassword: ''
		}
		setIsLoading(true)
		setNotice('')
		const { error } = await saveSuperAdminStandaloneEmployeeAccount({
			superAdminEmail,
			superAdminPassword,
			accountId: account.account_id,
			accountName: draft.accountName,
			accountEmail: draft.accountEmail,
			newPassword: draft.newPassword
		})
		if (error) {
			setIsLoading(false)
			setNotice(error.message)
			setNoticeType('error')
			return
		}

		const refreshError = await refreshStandaloneEmployeeAccounts()
		setIsLoading(false)
		setNotice(refreshError
			? `Standalone account saved, but the list could not be refreshed: ${refreshError.message}`
			: draft.newPassword
				? `Account details and password updated for ${account.account_name}.`
				: `Account details updated for ${account.account_name}.`)
		setNoticeType(refreshError ? 'error' : 'success')
	}

	const activeManagementSection = managementSections.find((section) =>
		section.id === activeSection
	) ?? managementSections[0]
	const sectionCounts = {
		'branch-admins': branches.length,
		accountants: accountants.length,
		'tafi-admins': tafiAdmins.length,
		'employee-staff': employeeStaff.length + standaloneEmployeeAccounts.length,
		'guest-accounts': guestAccounts.length,
		'download-data': null
	}

	return (
		<div className="dashboard-page super-admin-dashboard-page">
			<main className="super-admin-dashboard">
				<header className="super-admin-dashboard-header">
					<div className="super-admin-dashboard-brand">
						<img src={logoImage} alt="TAFI logo" />
						<div>
							<p className="eyebrow">Company administration</p>
							<h1>Super Admin Dashboard</h1>
						</div>
					</div>
					<Link to="/" className="super-admin-signout">
						<LogOut size={17} aria-hidden="true" />
						Sign out
					</Link>
				</header>

				<section className="super-admin-welcome">
					<span className="super-admin-welcome-icon"><Crown size={24} aria-hidden="true" /></span>
					<div>
						<h2>{isAuthorized ? 'Administrator management' : 'Super Admin access'}</h2>
						<p>
							{isAuthorized
								? 'Choose a sidebar section to manage branches, administrator accounts, or employee staff.'
								: 'Verify your credentials to manage branches, accounts, and employee staff.'}
						</p>
					</div>
				</section>

				<form className="super-admin-verify-form" onSubmit={loadBranches}>
					<div>
						<h2>Verify administrator</h2>
						<p>Enter your Super Admin credentials to load and manage branches.</p>
					</div>
					<label>
						<span>Super Admin email</span>
						<input
							type="email"
							value={superAdminEmail}
							onChange={(event) => setSuperAdminEmail(event.target.value)}
							autoComplete="username"
							required
						/>
					</label>
					<label>
						<span>Super Admin password</span>
						<input
							type="password"
							value={superAdminPassword}
							onChange={(event) => setSuperAdminPassword(event.target.value)}
							autoComplete="current-password"
							required
						/>
					</label>
					<button type="submit" className="super-admin-action-button" disabled={isLoading}>
						{isLoading ? 'Verifying...' : 'Verify and load branches'}
					</button>
				</form>

				{notice && <p className={`super-admin-notice ${noticeType}`} role="status">{notice}</p>}

				{isAuthorized && (
					<div className="super-admin-workspace">
						<aside className="super-admin-management-sidebar">
							<div className="super-admin-sidebar-heading">
								<p>Management</p>
								<h2>Management sections</h2>
							</div>
							<nav className="super-admin-section-nav" aria-label="Administrator management">
								{managementSections.map((section) => {
									const Icon = section.icon
									const count = sectionCounts[section.id]
									const countText = count === null
										? section.countLabel
										: section.id === 'branch-admins'
										? count === 1 ? 'branch' : section.countLabel
										: `${count} ${count === 1 ? 'account' : section.countLabel}`
									return (
										<button
											key={section.id}
											type="button"
											className={`super-admin-section-nav-item${activeSection === section.id ? ' active' : ''}`}
											aria-current={activeSection === section.id ? 'page' : undefined}
											onClick={() => setActiveSection(section.id)}
										>
											<span className="super-admin-section-nav-icon">
												<Icon size={19} aria-hidden="true" />
											</span>
											<span className="super-admin-section-nav-copy">
												<strong>{section.label}</strong>
												<small>{section.id === 'branch-admins' && count !== null
													? `${count} ${count === 1 ? 'branch' : section.countLabel}`
													: countText}</small>
											</span>
										</button>
									)
								})}
							</nav>
						</aside>

						<section className="super-admin-workspace-content" aria-labelledby="super-admin-section-title">
							<header className="super-admin-workspace-heading">
								<p className="eyebrow">{activeSection === 'download-data' ? 'Data export' : 'Account management'}</p>
								<h2 id="super-admin-section-title">{activeManagementSection.label}</h2>
								<p>{activeManagementSection.description}</p>
							</header>

							<div className="super-admin-section-panels">
								{activeSection === 'branch-admins' && (
									<>
										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<Building2 size={19} aria-hidden="true" />
												<div>
													<h2>Add branch and administrator</h2>
													<p>Each new branch is created with one Branch Admin account.</p>
												</div>
											</div>

											<form className="super-admin-branch-form" onSubmit={addBranch}>
												<label>
													<span>Branch name</span>
													<input value={branchName} onChange={(event) => setBranchName(event.target.value)} required />
												</label>
												<label>
													<span>Branch location</span>
													<input value={branchLocation} onChange={(event) => setBranchLocation(event.target.value)} placeholder="City or address" />
												</label>
												<div className="super-admin-form-divider">
													<ShieldCheck size={17} aria-hidden="true" />
													<span>Branch Admin account</span>
												</div>
												<label>
													<span>Admin name</span>
													<input value={adminName} onChange={(event) => setAdminName(event.target.value)} required />
												</label>
												<label>
													<span>Admin email</span>
													<input type="email" value={adminEmail} onChange={(event) => setAdminEmail(event.target.value)} autoComplete="off" required />
												</label>
												<label className="super-admin-full-width">
													<span>Temporary password (minimum 8 characters)</span>
													<input type="password" value={adminPassword} onChange={(event) => setAdminPassword(event.target.value)} minLength="8" autoComplete="new-password" required />
												</label>
												<button type="submit" className="super-admin-action-button super-admin-full-width" disabled={isLoading}>
													<Plus size={17} aria-hidden="true" />
													{isLoading ? 'Creating...' : 'Create branch and admin'}
												</button>
											</form>
										</section>

										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<Building2 size={19} aria-hidden="true" />
												<div>
													<h2>Branches</h2>
													<p>{branches.length} branch{branches.length === 1 ? '' : 'es'} registered</p>
												</div>
											</div>
											{branches.length ? (
												<div className="super-admin-branch-list">
													{branches.map((branch) => (
														<article className="super-admin-branch-item" key={branch.branch_id}>
															<div>
																<strong>{branch.branch_name}</strong>
																<span>{branch.branch_location || 'Location not provided'}</span>
															</div>
															<div>
																<strong>{branch.admin_name || 'Admin not assigned'}</strong>
																<span>{branch.admin_email || ''}</span>
															</div>
														</article>
													))}
												</div>
											) : (
												<p className="super-admin-empty-state">No branches have been created yet.</p>
											)}
										</section>
									</>
								)}

								{activeSection === 'accountants' && (
									<>
										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<Calculator size={19} aria-hidden="true" />
												<div>
													<h2>Create TAFI Accountant</h2>
													<p>Add an Accountant with a name, email, and password.</p>
												</div>
											</div>

											<form className="super-admin-branch-form" onSubmit={addAccountant}>
												<label>
													<span>Name</span>
													<input value={accountantName} onChange={(event) => setAccountantName(event.target.value)} autoComplete="name" required />
												</label>
												<label>
													<span>Email</span>
													<input type="email" value={accountantEmail} onChange={(event) => setAccountantEmail(event.target.value)} autoComplete="off" required />
												</label>
												<label className="super-admin-full-width">
													<span>Password (minimum 8 characters)</span>
													<input type="password" value={accountantPassword} onChange={(event) => setAccountantPassword(event.target.value)} minLength="8" autoComplete="new-password" required />
												</label>
												<button type="submit" className="super-admin-action-button super-admin-full-width" disabled={isLoading}>
													<Plus size={17} aria-hidden="true" />
													{isLoading ? 'Creating...' : 'Create TAFI Accountant'}
												</button>
											</form>
										</section>

										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<Calculator size={19} aria-hidden="true" />
												<div>
													<h2>TAFI Accountants</h2>
													<p>{accountants.length} account{accountants.length === 1 ? '' : 's'} registered</p>
												</div>
											</div>
											{accountants.length ? (
												<div className="super-admin-branch-list">
													{accountants.map((accountant) => (
														<article className="super-admin-branch-item" key={accountant.accountant_id}>
															<div>
																<strong>{accountant.accountant_name}</strong>
																<span>{accountant.accountant_email}</span>
															</div>
														</article>
													))}
												</div>
											) : (
												<p className="super-admin-empty-state">No TAFI Accountant accounts have been created yet.</p>
											)}
										</section>
									</>
								)}

								{activeSection === 'tafi-admins' && (
									<>
										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<ShieldCheck size={19} aria-hidden="true" />
												<div>
													<h2>Create TAFI Admin account</h2>
													<p>Add a new TAFI Admin with a name, email, and password.</p>
												</div>
											</div>

											<form className="super-admin-branch-form" onSubmit={addTafiAdmin}>
												<label>
													<span>Name</span>
													<input value={tafiAdminName} onChange={(event) => setTafiAdminName(event.target.value)} required />
												</label>
												<label>
													<span>Email</span>
													<input type="email" value={tafiAdminEmail} onChange={(event) => setTafiAdminEmail(event.target.value)} autoComplete="off" required />
												</label>
												<label className="super-admin-full-width">
													<span>Password (minimum 8 characters)</span>
													<input type="password" value={tafiAdminPassword} onChange={(event) => setTafiAdminPassword(event.target.value)} minLength="8" autoComplete="new-password" required />
												</label>
												<button type="submit" className="super-admin-action-button super-admin-full-width" disabled={isLoading}>
													<Plus size={17} aria-hidden="true" />
													{isLoading ? 'Creating...' : 'Create TAFI Admin'}
												</button>
											</form>
										</section>

										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<ShieldCheck size={19} aria-hidden="true" />
												<div>
													<h2>TAFI Admins</h2>
													<p>{tafiAdmins.length} account{tafiAdmins.length === 1 ? '' : 's'} registered</p>
												</div>
											</div>
											{tafiAdmins.length ? (
												<div className="super-admin-branch-list">
													{tafiAdmins.map((admin) => (
														<article className="super-admin-branch-item" key={admin.admin_id}>
															<div>
																<strong>{admin.admin_name}</strong>
																<span>{admin.admin_email}</span>
															</div>
														</article>
													))}
												</div>
											) : (
												<p className="super-admin-empty-state">No TAFI Admin accounts have been created yet.</p>
											)}
										</section>
									</>
								)}

								{activeSection === 'guest-accounts' && (
									<>
										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<UserRound size={19} aria-hidden="true" />
												<div>
													<h2>Create Guest account</h2>
													<p>Create a Guest account record with a name, email, and password.</p>
												</div>
											</div>

											<form className="super-admin-branch-form" onSubmit={addGuestAccount}>
												<label>
													<span>Name</span>
													<input value={guestName} onChange={(event) => setGuestName(event.target.value)} autoComplete="name" required />
												</label>
												<label>
													<span>Email</span>
													<input type="email" value={guestEmail} onChange={(event) => setGuestEmail(event.target.value)} autoComplete="off" required />
												</label>
												<label className="super-admin-full-width">
													<span>Password (minimum 8 characters)</span>
													<input type="password" value={guestPassword} onChange={(event) => setGuestPassword(event.target.value)} minLength="8" autoComplete="new-password" required />
												</label>
												<button type="submit" className="super-admin-action-button super-admin-full-width" disabled={isLoading}>
													<Plus size={17} aria-hidden="true" />
													{isLoading ? 'Creating...' : 'Create Guest account'}
												</button>
											</form>
										</section>

										<section className="super-admin-management-panel">
											<div className="super-admin-panel-heading">
												<UserRound size={19} aria-hidden="true" />
												<div>
													<h2>Guest accounts</h2>
													<p>{guestAccounts.length} account{guestAccounts.length === 1 ? '' : 's'} registered</p>
												</div>
											</div>
											{guestAccounts.length ? (
												<div className="super-admin-branch-list">
													{guestAccounts.map((guestAccount) => (
														<article className="super-admin-branch-item" key={guestAccount.guest_account_id}>
															<div>
																<strong>{guestAccount.guest_name}</strong>
																<span>{guestAccount.guest_email}</span>
															</div>
														</article>
													))}
												</div>
											) : (
												<p className="super-admin-empty-state">No Guest accounts have been created yet.</p>
											)}
										</section>
									</>
								)}

								{activeSection === 'employee-staff' && (
									<>
									<section className="super-admin-management-panel super-admin-employee-staff-panel">
										<div className="super-admin-panel-heading">
											<UserRound size={19} aria-hidden="true" />
											<div>
												<h2>Create independent staff account</h2>
												<p>
													Create a staff login that is not linked to an employee record. Its name is
													stored with the account.
												</p>
											</div>
										</div>
										<form
											className="super-admin-branch-form"
											onSubmit={createStandaloneEmployeeAccount}
										>
											<label>
												<span>Account name</span>
												<input
													value={standaloneAccountName}
													onChange={(event) => setStandaloneAccountName(event.target.value)}
													autoComplete="name"
													maxLength="200"
													required
												/>
											</label>
											<label>
												<span>Account email</span>
												<input
													type="email"
													value={standaloneAccountEmail}
													onChange={(event) => setStandaloneAccountEmail(event.target.value)}
													autoComplete="off"
													required
												/>
											</label>
											<label className="super-admin-full-width">
												<span>Password (minimum 8 characters)</span>
												<input
													type="password"
													value={standaloneAccountPassword}
													onChange={(event) => setStandaloneAccountPassword(event.target.value)}
													autoComplete="new-password"
													minLength="8"
													required
												/>
											</label>
											<button
												type="submit"
												className="super-admin-action-button super-admin-full-width"
												disabled={isLoading}
											>
												<Plus size={17} aria-hidden="true" />
												{isLoading ? 'Creating...' : 'Create independent account'}
											</button>
										</form>
									</section>

									<section className="super-admin-management-panel super-admin-employee-staff-panel">
										<div className="super-admin-panel-heading">
											<Users size={19} aria-hidden="true" />
											<div>
												<h2>Independent staff accounts</h2>
												<p>
													{standaloneEmployeeAccounts.length} account
													{standaloneEmployeeAccounts.length === 1 ? '' : 's'} not linked to employee records.
													Leave a password blank to keep it unchanged.
												</p>
											</div>
										</div>
										{standaloneEmployeeAccounts.length ? (
											<div className="super-admin-employee-table-wrap">
												<table className="super-admin-employee-table">
													<thead>
														<tr>
															<th scope="col">Account name</th>
															<th scope="col">Account email</th>
															<th scope="col">New / reset password</th>
															<th scope="col">Action</th>
														</tr>
													</thead>
													<tbody>
														{standaloneEmployeeAccounts.map((account) => {
															const formId = `standalone-account-form-${account.account_id}`
															const draft = standaloneAccountDrafts[account.account_id] ?? {
																accountName: account.account_name,
																accountEmail: account.account_email,
																newPassword: ''
															}
															return (
																<tr key={account.account_id}>
																	<td>
																		<input
																			form={formId}
																			value={draft.accountName}
																			onChange={(event) => updateStandaloneAccountDraft(
																				account.account_id,
																				'accountName',
																				event.target.value
																			)}
																			aria-label={`Account name for ${account.account_name}`}
																			maxLength="200"
																			required
																		/>
																	</td>
																	<td>
																		<input
																			form={formId}
																			type="email"
																			value={draft.accountEmail}
																			onChange={(event) => updateStandaloneAccountDraft(
																				account.account_id,
																				'accountEmail',
																				event.target.value
																			)}
																			aria-label={`Account email for ${account.account_name}`}
																			autoComplete="off"
																			required
																		/>
																	</td>
																	<td>
																		<input
																			form={formId}
																			type="password"
																			value={draft.newPassword}
																			onChange={(event) => updateStandaloneAccountDraft(
																				account.account_id,
																				'newPassword',
																				event.target.value
																			)}
																			aria-label={`New or reset password for ${account.account_name}`}
																			autoComplete="new-password"
																			minLength="8"
																			placeholder="Leave blank to keep current"
																		/>
																		<small>Password is hashed and cannot be viewed.</small>
																	</td>
																	<td>
																		<form
																			id={formId}
																			onSubmit={(event) => saveStandaloneEmployeeAccount(event, account)}
																		>
																			<button
																				type="submit"
																				className="super-admin-action-button super-admin-employee-save-button"
																				disabled={isLoading}
																			>
																				{isLoading
																					? 'Saving...'
																					: draft.newPassword
																						? 'Save and reset'
																						: 'Save account'}
																			</button>
																		</form>
																	</td>
																</tr>
															)
														})}
													</tbody>
												</table>
											</div>
										) : (
											<p className="super-admin-empty-state">No independent staff accounts yet.</p>
										)}
									</section>

									<section className="super-admin-management-panel super-admin-employee-staff-panel">
										<div className="super-admin-panel-heading">
											<Users size={19} aria-hidden="true" />
											<div>
												<h2>Employee staff accounts</h2>
												<p>
													{employeeStaff.length} employee{employeeStaff.length === 1 ? '' : 's'} listed.
													Leave an existing password field blank to keep that password.
												</p>
											</div>
										</div>
										<p className="super-admin-password-security-note">
											Passwords are stored as secure hashes and can never be viewed here. To help an employee
											who forgot a password, enter a new password in their row and save it.
										</p>
										{employeeStaff.length ? (
											<div className="super-admin-employee-table-wrap">
												<table className="super-admin-employee-table">
													<thead>
														<tr>
															<th scope="col">Employee</th>
															<th scope="col">Branch</th>
															<th scope="col">Employment</th>
															<th scope="col">Account email</th>
															<th scope="col">Password</th>
															<th scope="col">Action</th>
														</tr>
													</thead>
													<tbody>
														{employeeStaff.map((employee) => {
															const formId = `employee-account-form-${employee.employee_id}`
															const draft = employeeAccountDrafts[employee.employee_id] ?? {
																accountEmail: employee.account_email ?? '',
																newPassword: ''
															}
															const hasAccount = Boolean(employee.account_id)
															return (
																<tr key={employee.employee_id}>
																	<td>
																		<strong>{employee.employee_name}</strong>
																		<span>{employee.employee_code}</span>
																	</td>
																	<td>{employee.branch_name}</td>
																	<td>
																		{employmentStatusLabels[employee.employment_status]
																			?? employee.employment_status
																			?? 'Not set'}
																	</td>
																	<td>
																		<input
																			form={formId}
																			type="email"
																			value={draft.accountEmail}
																			onChange={(event) => updateEmployeeAccountDraft(
																				employee.employee_id,
																				'accountEmail',
																				event.target.value
																			)}
																			aria-label={`Account email for ${employee.employee_name}`}
																			autoComplete="off"
																			required
																		/>
																	</td>
																	<td>
																		<input
																			form={formId}
																			type="password"
																			value={draft.newPassword}
																			onChange={(event) => updateEmployeeAccountDraft(
																				employee.employee_id,
																				'newPassword',
																				event.target.value
																			)}
																			aria-label={`New or reset password for ${employee.employee_name}`}
																			autoComplete="new-password"
																			minLength="8"
																			required={!hasAccount}
																			placeholder={hasAccount
																				? 'Enter new password to reset'
																				: 'Set initial password'}
																		/>
																		<small>
																			{hasAccount
																				? 'Password is hashed. Leave blank to keep it.'
																				: 'At least 8 characters.'}
																		</small>
																	</td>
																	<td>
																		<form
																			id={formId}
																			onSubmit={(event) => saveEmployeeAccount(event, employee)}
																		>
																			<button
																				type="submit"
																				className="super-admin-action-button super-admin-employee-save-button"
																				disabled={isLoading}
																			>
																				{isLoading
																					? 'Saving...'
																					: hasAccount
																						? draft.newPassword
																							? 'Save and reset'
																							: 'Save email'
																						: 'Create account'}
																			</button>
																		</form>
																	</td>
																</tr>
															)
														})}
													</tbody>
												</table>
											</div>
										) : (
											<p className="super-admin-empty-state">No employee records were found.</p>
										)}
									</section>
									</>
								)}

								{activeSection === 'download-data' && (
									<DownloadData
										superAdminEmail={superAdminEmail}
										superAdminPassword={superAdminPassword}
									/>
								)}
							</div>
						</section>
					</div>
				)}
			</main>
		</div>
	)
}
