import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// Served by the API server at /portal/. `npm run dev` proxies API calls to a local server on :8080.
export default defineConfig({
  base: '/portal/',
  plugins: [react()],
  build: { outDir: '../server/api/public/portal', emptyOutDir: true },
  server: { proxy: { '/v1': 'http://localhost:8080' } },
});
