import { useEffect } from 'react';
import { NavLink, Outlet, Link, useNavigate } from 'react-router-dom';
import { BookOpenCheck, CalendarCheck, Code2, GraduationCap, Home, LogOut, Moon, Settings, Sparkles, Sun } from 'lucide-react';
import { useAuth } from '@/contexts/AuthContext';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils';
import logo from '@/assets/logo.jpg';
import InstallAppButton from './components/InstallAppButton';
import OfflineBanner from './components/OfflineBanner';
import { useApplyTheme, useTheme } from './lib/theme';
import { syncPushSubscription } from './lib/push';

export const NAV_ITEMS = [
  { to: '/app', label: 'Today', icon: CalendarCheck, end: true },
  { to: '/app/dsa', label: 'Striver DSA', icon: Code2 },
  { to: '/app/prompts', label: 'Claude Prompts', icon: Sparkles },
  { to: '/app/settings', label: 'Settings', icon: Settings },
];

function ThemeToggle({ className }) {
  const { resolved, toggle } = useTheme();
  return (
    <Button
      variant="ghost"
      size="icon"
      onClick={toggle}
      className={className}
      aria-label={resolved === 'dark' ? 'Switch to light mode' : 'Switch to dark mode'}
      title={resolved === 'dark' ? 'Light mode' : 'Dark mode'}
    >
      {resolved === 'dark' ? <Sun className="h-5 w-5" /> : <Moon className="h-5 w-5" />}
    </Button>
  );
}

export default function AppLayout() {
  const { user, studentInfo, signOut } = useAuth();
  const navigate = useNavigate();
  const { resolved } = useTheme();
  useApplyTheme(resolved);

  useEffect(() => {
    // Keep this device's push subscription attached to the signed-in account.
    syncPushSubscription().catch((err) => console.warn('[push] sync failed', err));
  }, [user?.id]);

  const logout = async () => {
    await signOut();
    navigate('/login', { replace: true, state: { message: 'You have been signed out.' } });
  };

  const name = studentInfo?.student_name || user?.email;

  return (
    <div className="flex min-h-screen bg-background text-foreground">
      {/* Desktop sidebar */}
      <aside className="sticky top-0 hidden h-screen w-64 shrink-0 flex-col border-r bg-card md:flex">
        <Link to="/app" className="flex items-center gap-3 px-5 py-5">
          <img src={logo} alt="" className="h-10 w-10 rounded-full object-cover ring-2 ring-secondary/60" />
          <div className="leading-tight">
            <p className="font-serif text-lg font-bold">ITM Daily</p>
            <p className="text-xs text-muted-foreground">Study planner</p>
          </div>
        </Link>
        <nav className="flex-1 space-y-1 px-3" aria-label="Planner">
          {NAV_ITEMS.map(({ to, label, icon: Icon, end }) => (
            <NavLink
              key={to}
              to={to}
              end={end}
              className={({ isActive }) => cn(
                'flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm font-medium transition-colors',
                isActive ? 'bg-primary text-primary-foreground shadow-sm' : 'text-muted-foreground hover:bg-muted hover:text-foreground',
              )}
            >
              <Icon className="h-5 w-5" aria-hidden /> {label}
            </NavLink>
          ))}
          <div className="my-3 border-t" />
          <Link to="/dashboard" className="flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm text-muted-foreground hover:bg-muted hover:text-foreground">
            <GraduationCap className="h-5 w-5" aria-hidden /> Batch Portal
          </Link>
          <Link to="/" className="flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm text-muted-foreground hover:bg-muted hover:text-foreground">
            <Home className="h-5 w-5" aria-hidden /> Batch Website
          </Link>
        </nav>
        <div className="space-y-3 border-t p-4">
          <InstallAppButton className="w-full" />
          <div className="flex items-center justify-between gap-2">
            <p className="min-w-0 truncate text-sm text-muted-foreground" title={name}>{name}</p>
            <div className="flex shrink-0">
              <ThemeToggle />
              <Button variant="ghost" size="icon" onClick={logout} aria-label="Log out" title="Log out">
                <LogOut className="h-5 w-5" />
              </Button>
            </div>
          </div>
        </div>
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        {/* Mobile header */}
        <header className="sticky top-0 z-40 flex items-center justify-between border-b bg-card/95 px-4 py-2.5 backdrop-blur md:hidden">
          <Link to="/app" className="flex items-center gap-2">
            <img src={logo} alt="" className="h-8 w-8 rounded-full object-cover" />
            <span className="font-serif text-lg font-bold">ITM Daily</span>
          </Link>
          <div className="flex items-center gap-1">
            <InstallAppButton size="sm" variant="outline" label="Install" />
            <ThemeToggle />
            <Button variant="ghost" size="icon" asChild aria-label="Batch Portal">
              <Link to="/dashboard"><BookOpenCheck className="h-5 w-5" /></Link>
            </Button>
            <Button variant="ghost" size="icon" onClick={logout} aria-label="Log out">
              <LogOut className="h-5 w-5" />
            </Button>
          </div>
        </header>
        <OfflineBanner />

        <main className="mx-auto w-full max-w-5xl flex-1 px-4 pb-28 pt-5 md:px-8 md:pb-10 md:pt-8">
          <Outlet />
        </main>

        {/* Mobile bottom navigation */}
        <nav
          aria-label="Planner"
          className="fixed inset-x-0 bottom-0 z-40 grid grid-cols-4 border-t bg-card/95 pb-[env(safe-area-inset-bottom)] backdrop-blur md:hidden"
        >
          {NAV_ITEMS.map(({ to, label, icon: Icon, end }) => (
            <NavLink
              key={to}
              to={to}
              end={end}
              className={({ isActive }) => cn(
                'flex flex-col items-center gap-0.5 py-2 text-[11px] font-medium',
                isActive ? 'text-primary' : 'text-muted-foreground',
              )}
            >
              <Icon className="h-5 w-5" aria-hidden />
              {label.replace('Claude ', '').replace('Striver ', '')}
            </NavLink>
          ))}
        </nav>
      </div>
    </div>
  );
}
