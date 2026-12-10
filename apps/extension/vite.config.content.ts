import { resolve } from 'node:path';
import { defineConfig } from 'vite';

/**
 * Builds the MV3 content script as a self-contained classic IIFE bundle
 * with zero external ES imports so Chrome injects it safely on any webpage.
 */
export default defineConfig({
  build: {
    target: 'es2022',
    outDir: 'dist',
    emptyOutDir: false,
    sourcemap: false,
    lib: {
      entry: resolve(__dirname, 'src/content/autofillContent.ts'),
      name: 'TalachabiContent',
      formats: ['iife'],
      fileName: () => 'content.js',
    },
    rollupOptions: {
      output: {
        inlineDynamicImports: true,
      },
    },
  },
});
