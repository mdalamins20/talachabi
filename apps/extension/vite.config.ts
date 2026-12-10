import { resolve } from 'node:path';
import { copyFileSync, existsSync, mkdirSync } from 'node:fs';
import { defineConfig, type Plugin } from 'vite';
import react from '@vitejs/plugin-react';

function copyExtensionStaticFiles(): Plugin {
  return {
    name: 'copy-extension-static-files',
    closeBundle() {
      const distDir = resolve(__dirname, 'dist');
      if (!existsSync(distDir)) mkdirSync(distDir, { recursive: true });
      copyFileSync(
        resolve(__dirname, 'manifest.json'),
        resolve(distDir, 'manifest.json'),
      );
      const iconsDir = resolve(distDir, 'icons');
      if (!existsSync(iconsDir)) mkdirSync(iconsDir, { recursive: true });
      for (const file of [
        'talachabi.svg',
        'icon-16.png',
        'icon-32.png',
        'icon-48.png',
        'icon-128.png',
      ]) {
        const src = resolve(__dirname, 'public/icons', file);
        if (existsSync(src)) {
          copyFileSync(src, resolve(iconsDir, file));
        }
      }
    },
  };
}

function stripNodeTopLevelAwaitForMv3(): Plugin {
  return {
    name: 'strip-node-top-level-await-for-mv3',
    transform(code, id) {
      if (!id.replace(/\\/g, '/').includes('libsodium-sumo')) return null;
      // Chrome MV3 Service Workers forbid top-level `await` at parse time.
      // libsodium-sumo's Node-only ESM branch uses top-level `await import('url'/'path')`
      // which is dead code in browsers but breaks MV3 service worker registration.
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
  plugins: [
    stripNodeTopLevelAwaitForMv3(),
    react(),
    copyExtensionStaticFiles(),
  ],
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
    modulePreload: false,
    outDir: 'dist',
    emptyOutDir: true,
    sourcemap: false,
    rollupOptions: {
      input: {
        popup: resolve(__dirname, 'index.html'),
        background: resolve(__dirname, 'src/background/serviceWorker.ts'),
      },
      output: {
        entryFileNames: (chunkInfo) => {
          if (chunkInfo.name === 'background') return 'background.js';
          return 'assets/[name]-[hash].js';
        },
        chunkFileNames: 'assets/[name]-[hash].js',
        assetFileNames: 'assets/[name]-[hash][extname]',
      },
    },
  },
});
