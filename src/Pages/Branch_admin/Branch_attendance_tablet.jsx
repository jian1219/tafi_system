import { useEffect, useState } from 'react'
import { Navigate, useLocation, useNavigate } from 'react-router-dom'
import { LogOut } from 'lucide-react'
import BranchAutomaticFacialAttendance from './Branch_automatic_facial_attendance'
import { revokeBranchAdminSession } from '../../lib/supabase'
import useRoleSessionExpiry from '../../lib/useRoleSessionExpiry'

export default function BranchAttendanceTablet() {
  const location = useLocation()
  const navigate = useNavigate()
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
    '/branch-attendance-tablet-login',
    'tafi-branch-admin-session'
  )

  useEffect(() => {
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch((error) => {
        console.error('Unable to register the tablet app service worker.', error)
      })
    }
  }, [])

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
    navigate('/branch-attendance-tablet-login', { replace: true })
  }

  if (!isSessionActive) {
    return <Navigate to="/branch-attendance-tablet-login" replace />
  }

  return (
    <main className="branch-attendance-tablet-page">
      <header className="branch-attendance-tablet-header">
        <div>
          <p>Tablet attendance</p>
          <strong>{branchAdmin?.branch_name || 'Branch Admin'}</strong>
        </div>
        <div className="branch-attendance-tablet-header-actions">
          <button type="button" onClick={handleLogout}>
            <LogOut size={17} aria-hidden="true" />
            Sign out
          </button>
        </div>
      </header>
      <BranchAutomaticFacialAttendance branchAdmin={branchAdmin} tabletLayout />
    </main>
  )
}
