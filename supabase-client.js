import { createClient } from '@supabase/supabase-js';
import { Capacitor } from '@capacitor/core';
import { KeychainAccess, SecureStorage } from '@aparajita/capacitor-secure-storage';
import { initializeMobileRuntime } from './mobile-runtime.js';
import './supabase-config.js';

const supabaseUrl = window.BHAVYA_SUPABASE_URL;
const supabaseAnonKey = window.BHAVYA_SUPABASE_ANON_KEY;

if (!supabaseUrl || !supabaseAnonKey) {
  window.dispatchEvent(new CustomEvent('bhavya-backend-error', {
    detail: 'Configure SUPABASE_URL and SUPABASE_ANON_KEY in supabase-config.js.'
  }));
} else {
  async function initializeSupabase() {
    const native = Capacitor.isNativePlatform();
    if (native) {
      await SecureStorage.setKeyPrefix('bhavya-auth-');
      await SecureStorage.setDefaultKeychainAccess(KeychainAccess.whenUnlockedThisDeviceOnly);
    }

    const client = createClient(supabaseUrl, supabaseAnonKey, {
      auth: {
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: true,
        ...(native ? { storage: SecureStorage } : {})
      }
    });
    window.supabaseClient = client;
    await initializeMobileRuntime(client);
    window.dispatchEvent(new Event('bhavya-backend-ready'));
  }

  initializeSupabase().catch(error => {
    const message = `Secure backend initialization failed: ${error.message}`;
    window.dispatchEvent(new CustomEvent('bhavya-backend-error', { detail: message }));
  });
}
