import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { WebVaultApp } from './WebVaultApp';
import './webVault.css';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <WebVaultApp />
  </StrictMode>,
);
