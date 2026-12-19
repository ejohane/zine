export type InstallPrompt = Event & {
  prompt: () => Promise<void>;
  userChoice: Promise<{ outcome: string }>;
};
export async function registerOffline(
  onReady: () => void,
  onUpdate: (registration: ServiceWorkerRegistration) => void,
  onError: () => void
) {
  if (!import.meta.env.PROD || !('serviceWorker' in navigator)) return;
  try {
    const registration = await navigator.serviceWorker.register(
      import.meta.env.BASE_URL + 'sw.js',
      // myzine.app serves the app at its root (the worker allows the wider scope); previews
      // keep it under /next/.
      {
        scope: location.pathname.startsWith(import.meta.env.BASE_URL)
          ? import.meta.env.BASE_URL
          : '/',
        updateViaCache: 'none',
      }
    );
    if (registration.waiting) onUpdate(registration);
    registration.addEventListener('updatefound', () => {
      registration.installing?.addEventListener('statechange', () => {
        if (registration.waiting && navigator.serviceWorker.controller) onUpdate(registration);
      });
    });
    await navigator.serviceWorker.ready;
    onReady();
  } catch {
    onError();
  }
}
