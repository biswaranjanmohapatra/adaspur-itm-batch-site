import { defineConfig } from "vite";
import react from "@vitejs/plugin-react-swc";
import { VitePWA } from "vite-plugin-pwa";
import path from "path";

const APP_NAME = "ITM Daily – Study Planner";

// https://vitejs.dev/config/
export default defineConfig({
  server: {
    host: "::",
    port: 8080,
    hmr: {
      overlay: false,
    },
  },
  plugins: [
    react(),
    VitePWA({
      // Custom service worker (src/sw.js) so it can handle Web Push and notification clicks.
      strategies: "injectManifest",
      srcDir: "src",
      filename: "sw.js",
      registerType: "prompt",
      injectRegister: false,
      includeAssets: [],
      includeManifestIcons: false,
      manifest: {
        id: "/app",
        name: APP_NAME,
        short_name: "ITM Daily",
        description:
          "Daily Striver A2Z DSA problems, a Claude prompt of the day, streaks and reminders for B.Sc ITM / MCA placement preparation.",
        lang: "en-IN",
        start_url: "/app?source=pwa",
        scope: "/",
        display: "standalone",
        display_override: ["standalone", "minimal-ui"],
        orientation: "any",
        background_color: "#0f2a4f",
        theme_color: "#0f2a4f",
        categories: ["education", "productivity"],
        icons: [
          { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
          { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
          { src: "/icons/icon-maskable-192.png", sizes: "192x192", type: "image/png", purpose: "maskable" },
          { src: "/icons/icon-maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
        ],
        shortcuts: [
          { name: "Today's DSA problems", short_name: "Striver DSA", url: "/app/dsa", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
          { name: "Claude prompt of the day", short_name: "Claude Prompt", url: "/app/prompts", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
        ],
      },
      injectManifest: {
        // Photos are large; they are cached on first view instead of up front.
        globPatterns: ["**/*.{js,css,html,ico,png,svg,woff2,webmanifest}"],
        globIgnores: ["**/assets/*.jpg", "**/assets/*.jpeg"],
        maximumFileSizeToCacheInBytes: 4 * 1024 * 1024,
      },
      devOptions: {
        enabled: false,
      },
    }),
  ],
  resolve: {
    alias: {
      "@": path.resolve(__dirname, "./src"),
    },
  },
});
