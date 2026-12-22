import { createRoot } from "react-dom/client";
import App from "./App.tsx";
import ConfigError from "./components/ConfigError.tsx";
import { supabaseConfigError } from "./integrations/supabase/client";
import "./index.css";

const root = createRoot(document.getElementById("root")!);

if (supabaseConfigError) {
  console.error(`[config] ${supabaseConfigError}`);
  root.render(<ConfigError message={supabaseConfigError} />);
} else {
  root.render(<App />);
}
