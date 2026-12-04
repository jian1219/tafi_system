import { useEffect, useState } from 'react'
import { Navigate, useLocation, useNavigate } from 'react-router-dom'
import { Download, LogOut } from 'lucide-react'
import BranchAutomaticFacialAttendance from './Branch_automatic_facial_attendance'
import { revokeBranchAdminSession } from '../../lib/supabase'
import useRoleSessionExpiry from '../../lib/useRoleSessionExpiry'

export default function BranchAttendanceTablet() {
  const location = useLocation()
  const navigate = useNavigate()
  const [installPromptEvent, setInstallPromptEvent] = useState(null)
  const [isInstalled, setIsInstalled] = useState(false)
  const [installMessage, setInstallMessage] = useState('')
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
    const standaloneQuery = window.matchMedia('(display-mode: standalone)')
    const updateInstalledState = () => {
      setIsInstalled(standaloneQuery.matches || window.navigator.standalone === true)
    }
    const handleBeforeInstallPrompt = (event) => {
      event.preventDefault()
      setInstallPromptEvent(event)
    }
    const handleAppInstalled = () => {
      setIsInstalled(true)
      setInstallPromptEvent(null)
      setInstallMessage('TAFI Tablet Attendance is installed.')
    }

    updateInstalledState()
    window.addEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
    window.addEventListener('appinstalled', handleAppInstalled)
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch((error) => {
        console.error('Unable to register the tablet app service worker.', error)
      })
    }

    return () => {
      window.removeEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
      window.removeEventListener('appinstalled', handleAppInstalled)
    }
  }, [])

  const handleInstall = async () => {
    if (!installPromptEvent) {
      setInstallMessage('Use your browser menu or Share menu and choose “Install app” or “Add to Home Screen”.')
      return
    }

    try {
      await installPromptEvent.prompt()
      const choice = await installPromptEvent.userChoice
      setInstallPromptEvent(null)
      setInstallMessage(choice.outcome === 'accepted' ? 'Installing TAFI Tablet Attendance…' : '')
    } catch (error) {
      console.error('Unable to open the tablet app installation prompt.', error)
      setInstallMessage('Installation prompt unavailable. Use your browser menu to add this app to the Home Screen.')
      setInstallPromptEvent(null)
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
          {installMessage && <p className="branch-attendance-tablet-install-message" role="status">{installMessage}</p>}
          {!isInstalled && (
            <button type="button" onClick={handleInstall}>
              <Download size={17} aria-hidden="true" />
              Install app
            </button>
          )}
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
