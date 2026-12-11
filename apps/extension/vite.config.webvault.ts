import { resolve } from 'node:path';
import { renameSync, existsSync } from 'node:fs';
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';

function renameAppHtmlToIndex(): Plugin {
  return {
    name: 'rename-app-html-to-index',
    closeBundle() {
      const outDir = resolve(__dirname, '../web/app');
      const src = resolve(outDir, 'app.html');
      const dst = resolve(outDir, 'index.html');
      if (existsSync(src)) {
        renameSync(src, dst);
      }
    },
  };
}

function stripNodeTopLevelAwait(): Plugin {
  return {
    name: 'strip-node-top-level-await-web',
    transform(code, id) {
      if (!id.replace(/\\/g, '/').includes('libsodium-sumo')) return null;
      const patched = code
        .replace(/var\s+url\s*=\s*await\s+import\(['"]url['"]\);?/g, '')
        .replace(/var\s+path\s*=\s*await\s+import\(['"]path['"]\);?/g, '')
        .replace(/__filename\s*=\s*url\.fileURLToPath\(import\.meta\.url\);?/g, '')
        .replace(/__dirname\s*=\s*path\.dirname\(__filename\);?/g, '');
      return { code: patched, map: null };
    },
  };
}

export default defineConfig({
  base: '/app/',
  plugins: [stripNodeTopLevelAwait(), react(), renameAppHtmlToIndex()],
  resolve: {
    alias: [
      {
        find: /^\.\/libsodium-sumo\.mjs$/,
        replacement: resolve(
          __dirname,
          'node_modules/libsodium-sumo/dist/modules-sumo-esm/libsodium-sumo.mjs',
        ),
      },
    ],
  },
  build: {
    target: 'es2022',
    outDir: resolve(__dirname, '../web/app'),
    emptyOutDir: true,
    sourcemap: false,
    rollupOptions: {
      input: {
        app: resolve(__dirname, 'app.html'),
      },
    },
  },
});
