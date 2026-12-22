/** Shown instead of the app when the Supabase environment variables are missing or invalid. */
export default function ConfigError({ message }: { message: string }) {
  return (
    <main className="flex min-h-screen items-center justify-center bg-[#0a0a12] p-4 text-gray-200">
      <section className="w-full max-w-lg rounded-xl border border-red-500/30 bg-[#12121c] p-6 sm:p-8">
        <h1 className="text-xl font-semibold text-red-300">Site configuration error</h1>
        <p className="mt-3 text-sm leading-6 text-gray-400">{message}</p>
        <p className="mt-3 text-xs text-gray-500">
          After setting the variables, restart the dev server or redeploy the site.
        </p>
      </section>
    </main>
  );
}
