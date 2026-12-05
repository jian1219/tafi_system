import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { ArrowDownToLine, ArrowRight, LockKeyhole, Store, UserRound } from 'lucide-react'
import { verifyBranchAdminCredentials } from '../../lib/supabase'
import logoImage from '../../images/Tafi logo transparent.png'

export default function BranchAdminLogin({
  redirectTo = '/branch-admin-dashboard',
  attendanceTablet = false
}) {
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [loginMessage, setLoginMessage] = useState('')
  const [isSubmitting, setIsSubmitting] = useState(false)
  const [installPrompt, setInstallPrompt] = useState(null)
  const [isAppInstalled, setIsAppInstalled] = useState(() => (
    attendanceTablet && window.matchMedia('(display-mode: standalone)').matches
  ))
  const [installMessage, setInstallMessage] = useState('')
  const navigate = useNavigate()

  useEffect(() => {
    if (!attendanceTablet) return undefined

    const handleBeforeInstallPrompt = (event) => {
      event.preventDefault()
      setInstallPrompt(event)
    }
    const handleAppInstalled = () => {
      setInstallPrompt(null)
      setIsAppInstalled(true)
      setInstallMessage('TAFI Tablet Attendance is installed.')
    }

    window.addEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
    window.addEventListener('appinstalled', handleAppInstalled)

    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch((error) => {
        console.error('Unable to register the tablet app service worker.', error)
        setInstallMessage('The install feature could not be prepared. Refresh this page and try again.')
      })
    }

    return () => {
      window.removeEventListener('beforeinstallprompt', handleBeforeInstallPrompt)
      window.removeEventListener('appinstalled', handleAppInstalled)
    }
  }, [attendanceTablet])

  const handleInstallClick = async () => {
    setInstallMessage('')
    if (!installPrompt) {
      setInstallMessage('If no install prompt appears, open the browser menu and choose “Install app” or “Add to Home screen”.')
      return
    }

    try {
      await installPrompt.prompt()
      const { outcome } = await installPrompt.userChoice
      if (outcome === 'dismissed') setInstallMessage('Installation was cancelled.')
      setInstallPrompt(null)
    } catch (error) {
      console.error('Unable to open the tablet app install prompt.', error)
      setInstallMessage('Unable to open the install prompt. Use the browser menu to install or add this page to your home screen.')
      setInstallPrompt(null)
    }
  }

  const handleSubmit = async (event) => {
    event.preventDefault()
    setLoginMessage('')
    setIsSubmitting(true)
    const { profile, error } = await verifyBranchAdminCredentials(email, password)
    setIsSubmitting(false)

    if (error) {
      setLoginMessage(error.message)
    } else if (!profile) {
      setLoginMessage('Email or password is incorrect.')
    } else if (!profile.session_token) {
      setLoginMessage('Branch login did not return a session token. Apply the updated branch login SQL, then try again.')
    } else {
      try {
        window.sessionStorage.setItem('tafi-branch-admin-session', JSON.stringify(profile))
      } catch {
        // The route state still carries the profile when session storage is unavailable.
      }
      navigate(redirectTo, { state: { branchAdmin: profile } })
    }
  }

  return (
    <div className={`login-page role-login-page${attendanceTablet ? ' tablet-attendance-login-page' : ''}`}>
      <aside className="brand-panel role-login-brand">
        <div className="brand-badge">
          <img src={logoImage} alt="Triton ACCE Food Inc. logo" className="brand-logo" />
        </div>
        <div className="login-brand-message">
          <p className="eyebrow">
            {attendanceTablet
              ? 'TRITON ACCE FOOD INC. · TABLET ATTENDANCE'
              : 'TRITON ACCE FOOD INC. · BRANCH OPERATIONS'}
          </p>
          <h1>{attendanceTablet ? 'Attendance, ready for the day.' : 'Your branch, in view.'}</h1>
          <p className="brand-copy">
            {attendanceTablet
              ? 'Sign in with your Branch Admin account to open the dedicated attendance tablet.'
              : 'Keep daily attendance, team activity, and branch operations moving together.'}
          </p>
        </div>
        <p className="brand-reserve">One workspace. Every team in sync.</p>
      </aside>

      <main className="login-main">
        <section className="login-panel role-login-panel">
        <p className="role-tag admin-role-tag">
          <Store size={16} aria-hidden="true" />
          {attendanceTablet ? 'Branch Admin · Tablet attendance' : 'Branch Admin'}
        </p>
        <h2>{attendanceTablet ? 'Tablet attendance sign-in' : 'Welcome back'}</h2>
        <p className="login-description">
          {attendanceTablet
            ? 'Use the same email and password as your Branch Admin account.'
            : 'Sign in to manage your branch workspace.'}
        </p>

        <form className="login-form" onSubmit={handleSubmit}>
          <div className="input-group">
            <label htmlFor="branch-admin-email">Email</label>
            <div className="login-input-wrap">
              <UserRound className="login-input-icon" size={18} aria-hidden="true" />
              <input
                id="branch-admin-email"
                type="email"
                value={email}
                onChange={(event) => setEmail(event.target.value)}
                placeholder="Enter email"
                autoComplete="email"
                required
              />
            </div>
          </div>

          <div className="input-group">
            <label htmlFor="branch-admin-password">Password</label>
            <div className="login-input-wrap">
              <LockKeyhole className="login-input-icon" size={18} aria-hidden="true" />
              <input
                id="branch-admin-password"
                type="password"
                value={password}
                onChange={(event) => setPassword(event.target.value)}
                placeholder="Enter password"
                autoComplete="current-password"
                required
              />
            </div>
          </div>

          <button type="submit" className="login-button">
            {isSubmitting ? 'Signing in...' : 'Login'}
            <ArrowRight size={18} aria-hidden="true" />
          </button>
          {loginMessage && <p className="login-notice error" role="alert">{loginMessage}</p>}
        </form>

        {attendanceTablet ? (
          <>
            <div className="tablet-install-actions">
              {isAppInstalled ? (
                <p className="tablet-install-message" role="status">{installMessage || 'TAFI Tablet Attendance is installed.'}</p>
              ) : (
                <>
                  <button type="button" className="tablet-install-button" onClick={handleInstallClick}>
                    <ArrowDownToLine size={18} aria-hidden="true" />
                    Install app
                  </button>
                  {installMessage && <p className="tablet-install-message" role="status">{installMessage}</p>}
                </>
              )}
            </div>
            <Link to="/branch-admin-login" className="back-link">
              ← Branch Admin dashboard login
            </Link>
          </>
        ) : (
          <>
            <Link to="/branch-attendance-tablet-login" className="back-link">
              Open tablet facial attendance
            </Link>
            <Link to="/" className="back-link">
              ← Back to role selection
            </Link>
          </>
        )}
        </section>
      </main>
    </div>
  )
}
