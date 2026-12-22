import { Toaster } from "@/components/ui/toaster";
import { Toaster as Sonner } from "@/components/ui/sonner";
import { TooltipProvider } from "@/components/ui/tooltip";
import { PersistQueryClientProvider } from "@tanstack/react-query-persist-client";
import { BrowserRouter, Routes, Route } from "react-router-dom";
import { AuthProvider } from "@/contexts/AuthContext";
import Index from "./pages/Index";
import Login from "./pages/Login";
import Register from "./pages/Register";
import Dashboard from "./pages/Dashboard";
import Admin from "./pages/Admin";
import ProtectedRoute from "./components/ProtectedRoute";
import NotFound from "./pages/NotFound";
import ForgotPassword from "./pages/ForgotPassword";
import ResetPassword from "./pages/ResetPassword";
import AuthCallback from "./pages/AuthCallback";
import { queryClient, persistOptions } from "./app/queryClient";
import CacheGuard from "./app/CacheGuard";
import UpdatePrompt from "./app/components/UpdatePrompt";
import { lazy, Suspense } from "react";

// The planner is loaded on demand so the public batch site stays light.
const AppLayout = lazy(() => import("./app/AppLayout"));
const TodayPage = lazy(() => import("./app/pages/TodayPage"));
const DsaPage = lazy(() => import("./app/pages/DsaPage"));
const PromptsPage = lazy(() => import("./app/pages/PromptsPage"));
const SettingsPage = lazy(() => import("./app/pages/SettingsPage"));

const PlannerFallback = () => (
  <div role="status" className="flex min-h-[50vh] items-center justify-center text-sm text-muted-foreground">
    Loading…
  </div>
);

const App = () => (
  <PersistQueryClientProvider client={queryClient} persistOptions={persistOptions}>
    <TooltipProvider>
      <AuthProvider>
        <CacheGuard />
        <Toaster />
        <Sonner />
        <BrowserRouter>
          <UpdatePrompt />
          <Routes>
            <Route path="/" element={<Index />} />
            <Route path="/login" element={<Login />} />
            <Route path="/register" element={<Register />} />
            <Route path="/forgot-password" element={<ForgotPassword />} />
            <Route path="/reset-password" element={<ResetPassword />} />
            <Route path="/auth/callback" element={<AuthCallback />} />
            <Route 
              path="/dashboard" 
              element={
                <ProtectedRoute>
                  <Dashboard />
                </ProtectedRoute>
              } 
            />
            <Route 
              path="/admin" 
              element={
                <ProtectedRoute requireAdmin>
                  <Admin />
                </ProtectedRoute>
              } 
            />
            <Route
              path="/app"
              element={
                <ProtectedRoute>
                  <Suspense fallback={<PlannerFallback />}>
                    <AppLayout />
                  </Suspense>
                </ProtectedRoute>
              }
            >
              <Route index element={<Suspense fallback={<PlannerFallback />}><TodayPage /></Suspense>} />
              <Route path="dsa" element={<Suspense fallback={<PlannerFallback />}><DsaPage /></Suspense>} />
              <Route path="prompts" element={<Suspense fallback={<PlannerFallback />}><PromptsPage /></Suspense>} />
              <Route path="settings" element={<Suspense fallback={<PlannerFallback />}><SettingsPage /></Suspense>} />
            </Route>
            <Route path="*" element={<NotFound />} />
          </Routes>
        </BrowserRouter>
      </AuthProvider>
    </TooltipProvider>
  </PersistQueryClientProvider>
);

export default App;
