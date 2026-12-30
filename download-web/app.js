/* ============================================================================
 * ROADIX Download Page — Zero-Dependency Interactive Module
 * ============================================================================ */

const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/* ----------------------------------------------------------------------------
 * 1. Mobile Navigation Drawer
 * -------------------------------------------------------------------------- */
const menuToggle = document.getElementById('menu-toggle');
const mobileDrawer = document.getElementById('mobile-drawer');
const drawerBackdrop = document.getElementById('drawer-backdrop');
const drawerCloseBtn = document.getElementById('drawer-close');

function setDrawerOpen(open) {
  if (!mobileDrawer || !drawerBackdrop || !menuToggle) return;
  mobileDrawer.hidden = !open;
  drawerBackdrop.hidden = !open;
  menuToggle.setAttribute('aria-expanded', String(open));
  document.body.style.overflow = open ? 'hidden' : '';
  if (open) {
    drawerCloseBtn?.focus();
  } else {
    menuToggle.focus();
  }
}

menuToggle?.addEventListener('click', () => setDrawerOpen(true));
drawerCloseBtn?.addEventListener('click', () => setDrawerOpen(false));
drawerBackdrop?.addEventListener('click', () => setDrawerOpen(false));
document.querySelectorAll('[data-drawer-close]').forEach((el) => {
  el.addEventListener('click', () => {
    if (mobileDrawer && !mobileDrawer.hidden) setDrawerOpen(false);
  });
});

/* ----------------------------------------------------------------------------
 * 2. Role Switcher (For Motorists / For Mechanics)
 * -------------------------------------------------------------------------- */
const roleTabs = Array.from(document.querySelectorAll('[data-role-tab]'));
const rolePanels = {
  motorists: document.getElementById('panel-motorists'),
  mechanics: document.getElementById('panel-mechanics'),
};

function activateRoleTab(role, focusTab = false) {
  roleTabs.forEach((tab) => {
    const active = tab.dataset.roleTab === role;
    tab.classList.toggle('is-active', active);
    tab.setAttribute('aria-selected', String(active));
    tab.tabIndex = active ? 0 : -1;
    if (active && focusTab) tab.focus();
  });

  Object.entries(rolePanels).forEach(([key, panel]) => {
    if (!panel) return;
    const isSelected = key === role;
    panel.hidden = !isSelected;
    if (isSelected) {
      panel.querySelectorAll('.reveal').forEach((el) => el.classList.add('is-visible'));
    }
  });
}

roleTabs.forEach((tab, idx) => {
  tab.addEventListener('click', () => activateRoleTab(tab.dataset.roleTab));
  tab.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
      e.preventDefault();
      const next = roleTabs[(idx + (e.key === 'ArrowRight' ? 1 : -1) + roleTabs.length) % roleTabs.length];
      activateRoleTab(next.dataset.roleTab, true);
    }
  });
});

/* ----------------------------------------------------------------------------
 * 3. Inside ROADIX Screen Explorer (01..04)
 * -------------------------------------------------------------------------- */
const screenLabels = ['Sign In', 'Choose Your Role', 'One-Tap SOS Home', 'Upfront Itemized Quote'];
const screenTabs = Array.from(document.querySelectorAll('[data-screen]'));
const screenPanels = Array.from(document.querySelectorAll('[data-screen-panel]'));
const counterText = document.getElementById('screen-counter-text');
const counterLabel = document.getElementById('screen-counter-label');

function activateScreen(index) {
  screenTabs.forEach((tab) => {
    const active = Number(tab.dataset.screen) === index;
    tab.classList.toggle('is-active', active);
    tab.setAttribute('aria-selected', String(active));
  });

  screenPanels.forEach((panel) => {
    panel.hidden = Number(panel.dataset.screenPanel) !== index;
  });

  if (counterText) {
    counterText.textContent = `${String(index + 1).padStart(2, '0')} / ${String(screenTabs.length).padStart(2, '0')}`;
  }
  if (counterLabel) {
    counterLabel.textContent = screenLabels[index] || '';
  }
}

screenTabs.forEach((tab) => {
  tab.addEventListener('click', () => activateScreen(Number(tab.dataset.screen)));
});

/* ----------------------------------------------------------------------------
 * 4. Checksum Verification Disclosure
 * -------------------------------------------------------------------------- */
const verifyToggle = document.getElementById('verify-toggle');
const verifyCommands = document.getElementById('verify-commands');

verifyToggle?.addEventListener('click', () => {
  const expanded = verifyToggle.getAttribute('aria-expanded') === 'true';
  verifyToggle.setAttribute('aria-expanded', String(!expanded));
  if (verifyCommands) verifyCommands.hidden = expanded;
});

/* ----------------------------------------------------------------------------
 * 5. FAQ Accordion
 * -------------------------------------------------------------------------- */
document.querySelectorAll('.faq-trigger').forEach((trigger) => {
  trigger.addEventListener('click', () => {
    const expanded = trigger.getAttribute('aria-expanded') === 'true';
    const panelId = trigger.getAttribute('aria-controls');
    const panel = panelId ? document.getElementById(panelId) : null;
    trigger.setAttribute('aria-expanded', String(!expanded));
    if (panel) panel.hidden = expanded;
  });
});

/* ----------------------------------------------------------------------------
 * 6. Clipboard Copy Handlers (SHA-256 & Download Link)
 * -------------------------------------------------------------------------- */
async function copyText(text) {
  if (navigator.clipboard && window.isSecureContext) {
    await navigator.clipboard.writeText(text);
    return;
  }
  const textarea = document.createElement('textarea');
  textarea.value = text;
  textarea.setAttribute('readonly', '');
  textarea.style.position = 'fixed';
  textarea.style.opacity = '0';
  document.body.appendChild(textarea);
  textarea.select();
  document.execCommand('copy');
  textarea.remove();
}

document.querySelectorAll('[data-copy]').forEach((btn) => {
  const defaultLabel = btn.textContent.trim();
  let resetTimer;
  btn.addEventListener('click', async () => {
    const value = btn.getAttribute('data-copy');
    if (!value) return;
    try {
      await copyText(value);
      btn.textContent = 'Copied \u2713';
      clearTimeout(resetTimer);
      resetTimer = setTimeout(() => {
        btn.textContent = defaultLabel;
      }, 2200);
    } catch {
      btn.textContent = 'Select & copy manually';
    }
  });
});

/* ----------------------------------------------------------------------------
 * 7. Accessible QR Code Modal
 * -------------------------------------------------------------------------- */
const qrModal = document.getElementById('qr-modal');
const qrClose = document.getElementById('qr-close');
let lastQrTrigger = null;

function openQrModal(trigger) {
  if (!qrModal) return;
  lastQrTrigger = trigger || document.activeElement;
  if (typeof qrModal.showModal === 'function') {
    qrModal.showModal();
  } else {
    qrModal.setAttribute('open', '');
  }
}

function closeQrModal() {
  if (!qrModal) return;
  if (typeof qrModal.close === 'function') {
    qrModal.close();
  } else {
    qrModal.removeAttribute('open');
  }
  lastQrTrigger?.focus?.();
}

document.querySelectorAll('[data-open-qr]').forEach((trigger) => {
  trigger.addEventListener('click', () => openQrModal(trigger));
});

qrClose?.addEventListener('click', closeQrModal);
qrModal?.addEventListener('click', (e) => {
  if (e.target === qrModal) closeQrModal();
});

document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && mobileDrawer && !mobileDrawer.hidden) {
    setDrawerOpen(false);
  }
});

/* ----------------------------------------------------------------------------
 * 8. Progressive Scroll Reveal
 * -------------------------------------------------------------------------- */
const revealEls = Array.from(document.querySelectorAll('.reveal'));
if (prefersReducedMotion || !('IntersectionObserver' in window)) {
  revealEls.forEach((el) => el.classList.add('is-visible'));
} else {
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.02, rootMargin: '0px 0px 80px 0px' },
  );
  revealEls.forEach((el) => observer.observe(el));
}
