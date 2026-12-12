import { App } from '@capacitor/app';
import { AppLauncher } from '@capacitor/app-launcher';
import { Browser } from '@capacitor/browser';
import { Capacitor } from '@capacitor/core';
import { Clipboard } from '@capacitor/clipboard';
import { Directory, Encoding, Filesystem } from '@capacitor/filesystem';
import { Network } from '@capacitor/network';
import { Share } from '@capacitor/share';
import { SplashScreen } from '@capacitor/splash-screen';
import { StatusBar, Style } from '@capacitor/status-bar';
import capacitorConfig from './capacitor.config.json';

const isNative = Capacitor.isNativePlatform();
const nativeAuthRedirectUrl = `${capacitorConfig.appId}://auth/callback`;
const authRedirectUrl = isNative
  ? nativeAuthRedirectUrl
  : `${window.location.origin}${window.location.pathname}`;
let initialized = false;
let networkConnected = true;

function emit(name, detail) {
  window.dispatchEvent(new CustomEvent(name, { detail }));
}

function setNetworkStatus(status) {
  networkConnected = status.connected;
  emit('bhavya-network-status', {
    connected: status.connected,
    connectionType: status.connectionType
  });
}

function handleBackButton() {
  const invoiceModal = document.getElementById('invoice-modal');
  if (invoiceModal && !invoiceModal.classList.contains('hidden')) {
    window.closeInvoiceModal();
    return;
  }

  const tabs = ['order', 'history', 'catalog', 'team'];
  const activeTab = tabs.find(tab => !document.getElementById(`view-${tab}`)?.classList.contains('hidden'));
  if (activeTab && activeTab !== 'order') {
    window.switchMainTab('order');
    return;
  }

  App.exitApp();
}

function safeFilename(filename) {
  return filename.replace(/[^a-zA-Z0-9._-]/g, '_');
}

function downloadBlob(blob, filename) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = safeFilename(filename);
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

async function blobToBase64(blob) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = '';
  const chunkSize = 0x8000;
  for (let offset = 0; offset < bytes.length; offset += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + chunkSize));
  }
  return btoa(binary);
}

async function saveOrShareBlob(blob, filename, mimeType, title) {
  if (!isNative) {
    downloadBlob(blob, filename);
    return 'downloaded';
  }

  const path = safeFilename(filename);
  const isText = mimeType.startsWith('text/');
  const data = isText ? await blob.text() : await blobToBase64(blob);
  const file = await Filesystem.writeFile({
    path,
    data,
    directory: Directory.Cache,
    ...(isText ? { encoding: Encoding.UTF8 } : {})
  });
  const { value: canShare } = await Share.canShare();
  if (!canShare) throw new Error('Native file sharing is not available on this device.');
  await Share.share({
    title,
    text: title,
    files: [file.uri],
    dialogTitle: title
  });
  return 'shared';
}

async function generateInvoicePdf(element, filename) {
  const { default: html2pdf } = await import('html2pdf.js');
  const blob = await html2pdf()
    .set({
      margin: 8,
      image: { type: 'jpeg', quality: 0.96 },
      html2canvas: { scale: 2, useCORS: true, backgroundColor: '#ffffff', scrollY: 0 },
      jsPDF: { unit: 'mm', format: 'a4', orientation: 'portrait' },
      pagebreak: { mode: ['css', 'legacy'] }
    })
    .from(element)
    .outputPdf('blob');
  if (!(blob instanceof Blob)) throw new Error('PDF generation did not return a file.');
  return saveOrShareBlob(blob, filename, 'application/pdf', 'Bhavya Enterprises invoice');
}

async function openExternalUrl(url) {
  if (isNative) {
    const { value: canOpen } = await AppLauncher.canOpenUrl({ url });
    if (canOpen) {
      await AppLauncher.openUrl({ url });
      return;
    }
    await Browser.open({ url });
    return;
  }
  window.open(url, '_blank', 'noopener,noreferrer');
}

async function copyText(text) {
  if (isNative) {
    await Clipboard.write({ string: text });
    return;
  }
  if (navigator.clipboard?.writeText) {
    await navigator.clipboard.writeText(text);
    return;
  }
  throw new Error('Clipboard access is unavailable in this browser.');
}

export async function initializeMobileRuntime(supabaseClient) {
  if (initialized) return;
  initialized = true;

  try {
    setNetworkStatus(await Network.getStatus());
    await Network.addListener('networkStatusChange', setNetworkStatus);
  } catch (error) {
    console.error('Network status monitoring could not be initialized:', error);
    emit('bhavya-mobile-error', 'Network status monitoring is unavailable.');
  }

  if (!isNative) return;

  try {
    await StatusBar.setStyle({ style: Style.Light });
    await StatusBar.setBackgroundColor({ color: '#0a0f1c' });
    await StatusBar.setOverlaysWebView({ overlay: false });
  } catch (error) {
    console.error('Native status bar setup failed:', error);
    emit('bhavya-mobile-error', 'The native status bar could not be configured.');
  }

  try {
    await App.addListener('appUrlOpen', ({ url }) => emit('bhavya-auth-url', url));
    const launchUrl = await App.getLaunchUrl();
    if (launchUrl?.url) emit('bhavya-auth-url', launchUrl.url);
    await App.addListener('appStateChange', ({ isActive }) => {
      if (isActive) supabaseClient.auth.startAutoRefresh();
      else supabaseClient.auth.stopAutoRefresh();
    });
    await App.addListener('backButton', handleBackButton);
  } catch (error) {
    console.error('Native application lifecycle setup failed:', error);
    emit('bhavya-mobile-error', 'Some native navigation or authentication-link features are unavailable.');
  }

  try {
    await SplashScreen.hide();
  } catch (error) {
    console.error('Native splash screen could not be dismissed:', error);
    emit('bhavya-mobile-error', 'The splash screen could not be dismissed.');
  }
}

window.mobileRuntime = Object.freeze({
  appId: capacitorConfig.appId,
  authRedirectUrl,
  get isNative() {
    return isNative;
  },
  get networkConnected() {
    return networkConnected;
  },
  initialize: initializeMobileRuntime,
  openExternalUrl,
  saveOrShareBlob,
  generateInvoicePdf,
  copyText
});
