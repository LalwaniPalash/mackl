import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  server: {
    host: '127.0.0.1',
    proxy: {
      '/ws': {
        target: 'http://127.0.0.1:47800',
        ws: true,
      },
      '/healthz': {
        target: 'http://127.0.0.1:47800',
      },
    },
  },
});
