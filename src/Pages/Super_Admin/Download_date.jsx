import { useState } from 'react'
import { Download, FileText } from 'lucide-react'
import { getSuperAdminExportData } from '../../lib/supabase'

const exportModules = [
	{ id: 'employee-management', label: 'Employee Management' },
	{ id: 'payroll-finance', label: 'Payroll & Finance' },
	{ id: 'sales', label: 'Sales' },
	{ id: 'expense', label: 'Expense' },
	{ id: 'inventory', label: 'Inventory' }
]

const accountTablesWithReplacementPasswords = new Set([
	'accountant',
	'branch_admin',
	'employee_account',
	'tafi_admin'
])

const sqlTableImportOrder = [
	'branch',
	'branch_admin',
	'accountant',
	'tafi_admin',
	'employee',
	'employee_account',
	'branch_employee_attendance_submission',
	'branch_employee_contribution',
	'branch_employee_cash_advance',
	'branch_employee_cash_advance_loan',
	'branch_employee_cash_advance_payment',
	'branch_employee_hdmf_loan',
	'branch_employee_hdmf_payment',
	'branch_employee_holiday_pay',
	'branch_employee_holiday_pay_base',
	'branch_employee_holiday_pay_rule',
	'branch_employee_leave_credit_adjustment',
	'branch_employee_leave_request',
	'branch_employee_overtime_hours',
	'branch_employee_other_deduction',
	'branch_employee_payroll_addition',
	'branch_employee_undertime_deduction',
	'branch_facial_attendance_log',
	'branch_facial_attendance_punch',
	'branch_facial_attendance_scan_state',
	'branch_weekly_payroll_snapshot',
	'branch_weekly_payroll_snapshot_item',
	'employee_app_cash_advance_request',
	'employee_attendance',
	'employee_attendance_period_control',
	'employee_attendance_period_unlock_request',
	'payroll_run',
	'payroll_item',
	'branch_sales_ingredients',
	'branch_sales_recipes',
	'branch_sales_recipe_ingredients',
	'branch_sales_daily_dish_sales',
	'cash_receipts_journal',
	'food_panda_transaction',
	'gcash_transaction',
	'refund_summary',
	'sales_discounts',
	'targets',
	'deposit',
	'branch_cdj',
	'tafi_cdj',
	'tafi_ap_supplier_masterlist',
	'tafi_ap_subsidiary_ledger',
	'inventory_information',
	'tafi_stock_inventory',
	'branch_inventory',
	'branch_inventory_daily_log',
	'branch_inventory_ref',
	'branch_inventory_ref_history',
	'branch_inventory_ref_stock_in_history',
	'tafi_admin_stock_in_scans',
	'tafi_stock_request_preparations',
	'tafi_stock_request_preparation_items',
	'branch_stock_requests',
	'branch_stock_receipt_history',
	'branch_stock_in_record',
	'branch_stock_card',
	'stock_in_records',
	'stock_out_records',
	'inventory_add_manually_history',
	'tafi_admin_branch_inventory_adjustment_history',
	'accountant_inventory_stock_card',
	'tafi_summary_stock_record'
]

const sqlTableImportRank = new Map(
	sqlTableImportOrder.map((tableName, index) => [tableName, index])
)
const sqlPartCharacterLimit = 450000
const sqlRowBatchCharacterLimit = 30000

const getCurrentMonth = () => {
	const now = new Date()
	return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`
}

const quoteIdentifier = (identifier) => `"${identifier.replace(/"/g, '""')}"`
const quoteSqlString = (value) => `'${value.replace(/'/g, "''")}'`

const orderTablesForImport = (tables) => [...tables].sort((first, second) => {
	const firstRank = sqlTableImportRank.get(first.name)
	const secondRank = sqlTableImportRank.get(second.name)
	if (firstRank === undefined || secondRank === undefined) {
		throw new Error('The SQL import order is missing a table. Update the export configuration before downloading.')
	}
	return firstRank - secondRank
})

const createInsertStatement = (table, rows, firstRowNumber) => {
	if (!Array.isArray(table.columns) || table.columns.length === 0) {
		throw new Error(`The export did not provide insertable columns for ${table.name}.`)
	}

	const columns = table.columns.filter((column) => column !== 'password_hash')
	const targetColumns = [...columns]
	const selectExpressions = columns.map((column) => `imported_row.${quoteIdentifier(column)}`)
	if (accountTablesWithReplacementPasswords.has(table.name)) {
		targetColumns.push('password_hash')
		selectExpressions.push(
			"extensions.crypt(pg_catalog.gen_random_uuid()::text, extensions.gen_salt('bf'))"
		)
	}

	const tableIdentifier = `public.${quoteIdentifier(table.name)}`
	const jsonRows = quoteSqlString(JSON.stringify(rows))
	const lastRowNumber = firstRowNumber + rows.length - 1
	return [
		`-- ${table.name}: rows ${firstRowNumber}-${lastRowNumber}`,
		`INSERT INTO ${tableIdentifier} (${targetColumns.map(quoteIdentifier).join(', ')})`,
		`SELECT ${selectExpressions.join(', ')}`,
		`FROM jsonb_populate_recordset(NULL::${tableIdentifier}, ${jsonRows}::jsonb) AS imported_row;`
	].join('\n')
}

const createTableInsertStatements = (table) => {
	const rows = Array.isArray(table.rows) ? table.rows : []
	const statements = []
	let batch = []

	const flushBatch = () => {
		if (!batch.length) return
		const firstRowNumber = statements.reduce((total, statement) => {
			const match = statement.match(/rows \d+-(\d+)/)
			return match ? Number(match[1]) : total
		}, 0) + 1
		statements.push(createInsertStatement(table, batch, firstRowNumber))
		batch = []
	}

	rows.forEach((row) => {
		if (!row || typeof row !== 'object' || Array.isArray(row)) {
			throw new Error(`The ${table.name} export contains an invalid row.`)
		}
		const candidate = JSON.stringify([...batch, row])
		if (batch.length && candidate.length > sqlRowBatchCharacterLimit) {
			flushBatch()
		}
		batch.push(row)
	})
	flushBatch()
	return statements
}

const createImportStatements = (exportedModules) => {
	const statements = []
	let recordCount = 0

	exportedModules.forEach(({ module, tables }) => {
		const orderedTables = orderTablesForImport(tables)
		orderedTables.forEach((table) => {
			if (!Array.isArray(table.rows)) {
				throw new Error(`The ${table.name} export returned an invalid row list.`)
			}
			recordCount += table.rows.length
			createTableInsertStatements(table).forEach((statement) => {
				statements.push(`-- ${module.label}\n${statement}`)
			})
		})
	})

	return { statements, recordCount }
}

const renderSqlPart = (statements, selectedMonth, partNumber, partCount) => [
	'-- TAFI system data import. This file contains data only; it does not create schema objects.',
	'-- First install the matching TAFI schema migrations in the target Supabase project.',
	'-- Run numbered parts in order, one at a time. Each part is its own transaction.',
	'-- Super Admin credentials are not transferred. Create a Super Admin in the target separately with a new password.',
	'-- Password hashes are not transferred. Imported Branch Admin, Accountant, Employee, and TAFI Admin accounts receive random replacement hashes; reset their passwords after creating a Super Admin in the target project.',
	'-- Uploaded files, images, attachment records, and active sessions are not included.',
	'-- Parent loan and stock-request rows may include older dates to preserve foreign-key relationships.',
	'-- Database-generated summaries are rebuilt by the target project triggers from the imported source records.',
	`-- Selected activity month: ${selectedMonth}`,
	`-- Part ${partNumber} of ${partCount}`,
	'BEGIN;',
	...statements,
	'COMMIT;',
	''
].join('\n\n')

const splitIntoSqlParts = (statements, selectedMonth) => {
	const statementGroups = []
	let currentGroup = []
	let currentSize = 0

	statements.forEach((statement) => {
		const statementSize = statement.length + 2
		if (currentGroup.length && currentSize + statementSize > sqlPartCharacterLimit) {
			statementGroups.push(currentGroup)
			currentGroup = []
			currentSize = 0
		}
		if (statementSize > sqlPartCharacterLimit) {
			throw new Error('One data row is too large for a SQL Editor part. Reduce the selected export scope and try again.')
		}
		currentGroup.push(statement)
		currentSize += statementSize
	})
	if (currentGroup.length) statementGroups.push(currentGroup)

	return statementGroups.map((group, index) => renderSqlPart(
		group,
		selectedMonth,
		index + 1,
		statementGroups.length
	))
}

const downloadBlob = (fileName, blob) => {
	const downloadUrl = URL.createObjectURL(blob)
	const downloadLink = document.createElement('a')
	downloadLink.href = downloadUrl
	downloadLink.download = fileName
	document.body.appendChild(downloadLink)
	downloadLink.click()
	downloadLink.remove()
	window.setTimeout(() => URL.revokeObjectURL(downloadUrl), 1000)
}

export default function DownloadData({ superAdminEmail, superAdminPassword }) {
	const [selectedMonth, setSelectedMonth] = useState(getCurrentMonth)
	const [isExporting, setIsExporting] = useState(false)
	const [notice, setNotice] = useState('')
	const [noticeType, setNoticeType] = useState('')

	const downloadAllData = async (event) => {
		event.preventDefault()
		if (!selectedMonth) {
			setNotice('Choose a month before starting the export.')
			setNoticeType('error')
			return
		}

		setIsExporting(true)
		setNotice('Preparing the SQL export. This may take a few minutes.')
		setNoticeType('')

		try {
			const monthStart = `${selectedMonth}-01`
			const exportedModules = []
			for (const module of exportModules) {
				setNotice(`Loading ${module.label}...`)
				const { data, error } = await getSuperAdminExportData(
					superAdminEmail,
					superAdminPassword,
					module.id,
					module.id === 'employee-management' ? null : monthStart
				)
				if (error) throw error
				if (!data || !Array.isArray(data.tables)) {
					throw new Error(`The ${module.label} export returned an unexpected response.`)
				}
				exportedModules.push({ module, tables: data.tables })
			}

			setNotice('Preparing SQL insert statements...')
			const { statements, recordCount } = createImportStatements(exportedModules)
			if (recordCount === 0) {
				setNotice('No records were found for the selected export.')
				setNoticeType('error')
				return
			}
			const sqlParts = splitIntoSqlParts(statements, selectedMonth)
			if (sqlParts.length === 1) {
				downloadBlob(
					`TAFI-data-${selectedMonth}.sql`,
					new Blob([sqlParts[0]], { type: 'application/sql;charset=utf-8' })
				)
				setNotice(`Downloaded ${recordCount.toLocaleString()} records as a SQL file.`)
			} else {
				setNotice('Packaging the SQL parts for download...')
				const { strToU8, zipSync } = await import('fflate')
				const archiveFiles = {
					'README.sql': strToU8([
						'-- TAFI data export for Supabase.',
						'-- Install the matching schema first, then run part_001.sql, part_002.sql, and the remaining parts in numeric order.',
						'-- Super Admin credentials are not transferred; create one in the target project using a new password.',
						'-- Password hashes, active sessions, uploaded files, images, and attachment records are not transferred.',
						'-- Imported account rows have random replacement password hashes; reset those accounts after creating a Super Admin in the target project.',
						'-- Parent loan and stock-request rows may include older dates to preserve foreign-key relationships.',
						''
					].join('\n'))
				}
				sqlParts.forEach((part, index) => {
					archiveFiles[`part_${String(index + 1).padStart(3, '0')}.sql`] = strToU8(part)
				})
				downloadBlob(
					`TAFI-data-${selectedMonth}-sql-parts.zip`,
					new Blob([zipSync(archiveFiles, { level: 6 })], { type: 'application/zip' })
				)
				setNotice(`Downloaded ${recordCount.toLocaleString()} records as ${sqlParts.length} numbered SQL parts. Extract the ZIP and run the parts in order.`)
			}
			setNoticeType('success')
		} catch (error) {
			setNotice(error instanceof Error ? error.message : 'Unable to export the selected data.')
			setNoticeType('error')
		} finally {
			setIsExporting(false)
		}
	}

	return (
		<section className="super-admin-management-panel super-admin-download-panel">
			<div className="super-admin-panel-heading">
				<FileText size={19} aria-hidden="true" />
				<div>
					<h2>Download company data</h2>
					<p>Generate SQL INSERT statements that you can run in the matching new Supabase project.</p>
				</div>
			</div>

			<div className="super-admin-export-summary">
				{exportModules.map((module) => (
					<span key={module.id}>{module.label}</span>
				))}
			</div>

			<form className="super-admin-branch-form" onSubmit={downloadAllData}>
				<label>
					<span>Month for dated payroll, finance, sales, expense, and inventory activity</span>
					<input
						type="month"
						value={selectedMonth}
						onChange={(event) => setSelectedMonth(event.target.value)}
						required
					/>
				</label>
				<p className="super-admin-export-current-note">
					Employee information and current inventory balances are unfiltered. Older loan/request rows may be included to preserve links; imported staff/admin accounts need new passwords. Password hashes, sessions, and uploaded files, images, and attachment records are not transferred.
				</p>
				<button
					type="submit"
					className="super-admin-action-button super-admin-full-width"
					disabled={isExporting}
				>
					<Download size={17} aria-hidden="true" />
					{isExporting ? 'Preparing SQL download...' : 'Download SQL data'}
				</button>
			</form>

			{notice && (
				<p className={`super-admin-notice ${noticeType}`} role="status" aria-live="polite">
					{notice}
				</p>
			)}
		</section>
	)
}
