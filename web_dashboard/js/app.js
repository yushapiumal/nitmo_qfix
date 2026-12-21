// --------------------------------------------------------------------------
// FIREBASE INITIALIZATION
// --------------------------------------------------------------------------
const firebaseConfig = {
  apiKey: "AIzaSyDFUCyfEEL55XPZJCIfRG5BKxQaAEmgJo4",
  authDomain: "queuefix-d8ec5.firebaseapp.com",
  databaseURL: "https://queuefix-d8ec5-default-rtdb.firebaseio.com",
  projectId: "queuefix-d8ec5",
  storageBucket: "queuefix-d8ec5.appspot.com",
  messagingSenderId: "58727645973"
};

const RTDB_BASE_URL = "https://queuefix-d8ec5-default-rtdb.firebaseio.com";
let firebaseAuth = null;
let firebaseDb = null;
let firebaseStorage = null;
let rtdbConnected = false;
let dashboardInitializedForUid = null;

try {
  if (typeof firebase !== 'undefined') {
    firebase.initializeApp(firebaseConfig);
    if (typeof firebase.auth === 'function') {
      firebaseAuth = firebase.auth();
    }
    firebaseDb = firebase.database();
    if (typeof firebase.storage === 'function') {
      firebaseStorage = firebase.storage();
    }
  }
} catch (e) {
  console.warn("Firebase initialization notice:", e);
}

async function getFirebaseIdToken(forceRefresh = false) {
  if (!firebaseAuth || !firebaseAuth.currentUser) return null;
  try {
    return await firebaseAuth.currentUser.getIdToken(forceRefresh);
  } catch (e) {
    console.warn("Failed to retrieve Firebase ID token:", e);
    return null;
  }
}

async function buildAuthenticatedRtdbUrl(path, queryParams = {}, forceRefresh = false) {
  const cleanPath = path.startsWith('/') ? path : `/${path}`;
  const url = new URL(`${RTDB_BASE_URL}${cleanPath}`);
  Object.entries(queryParams || {}).forEach(([k, v]) => {
    if (v !== undefined && v !== null) {
      url.searchParams.set(k, String(v));
    }
  });
  const token = await getFirebaseIdToken(forceRefresh);
  if (token) {
    url.searchParams.set('auth', token);
  }
  return url.toString();
}

async function rtdbFetch(path, options = {}, queryParams = {}) {
  const url = await buildAuthenticatedRtdbUrl(path, queryParams, false);
  const res = await fetch(url, options);
  if (res.status === 401 && firebaseAuth && firebaseAuth.currentUser) {
    const retryUrl = await buildAuthenticatedRtdbUrl(path, queryParams, true);
    return await fetch(retryUrl, options);
  }
  return res;
}

// --------------------------------------------------------------------------
// STATE MANAGEMENT
// --------------------------------------------------------------------------
let allItems = [];
let filteredItems = [];
const savedViewMode = localStorage.getItem('wijaya_dashboard_view_mode');
let currentViewMode = savedViewMode || (window.innerWidth < 640 ? 'grid' : 'table');
let currentSearchQuery = '';
let selectedCategory = 'ALL';
let selectedStockFilter = 'ALL';
let selectedSort = 'NEWEST';
let activeDrawerItem = null;
let isBulkCategoryMode = false;
const selectedItemKeys = new Set();

// Pagination State
let currentPage = 1;
let pageSize = parseInt(localStorage.getItem('wijaya_dashboard_page_size'), 10) || 25;

// Tab Navigation & Activity Log State
let currentMainTab = 'catalog';
let pendingDeleteItemKey = null;
let activityLogs = [];
let stockLogs = [];
let computedActivityEvents = [];
let filteredActivityEvents = [];
let dailyActivityGroups = [];
let selectedActivityRange = 'ALL';
let selectedActivityAction = 'ALL';
let selectedActivityDate = 'ALL';
let activitySearchQuery = '';
let activityCurrentPage = 1;
let activityPageSize = 25;
let stockMovementsLimit = 50;
let stockMovementsFilter = 'ALL';

// --------------------------------------------------------------------------
// FIREBASE AUTHENTICATION & ROLE-BASED USER MANAGEMENT
// --------------------------------------------------------------------------
const MASTER_ADMIN_EMAIL = 'wijayaadmin@gmail.com';
let currentUserProfile = null;
let allUsersList = [];
let usersListenerAttached = false;
let secondaryAuthApp = null;
let webAuthMode = 'signin'; // 'signin' | 'signup'
let isProcessingSelfSignup = false;
let isHandlingManualLogin = false;
let knownPendingUserIds = new Set();
let usersInitialLoadDone = false;

function isMasterAdminEmail(email) {
  return String(email || '').trim().toLowerCase() === MASTER_ADMIN_EMAIL;
}

function normalizeUserRole(raw) {
  const s = String(raw || '').trim().toLowerCase().replace(/[\s-]+/g, '_');
  if (s === 'admin' || s === 'administrator') return 'admin';
  if (s === 'stock_manager' || s === 'stockmanager' || s === 'stk_control' || s === 'manager') {
    return 'stock_manager';
  }
  return 'staff';
}

function getRoleDisplayLabel(role) {
  const r = normalizeUserRole(role);
  if (r === 'admin') return 'Admin';
  if (r === 'stock_manager') return 'Stock Manager';
  return 'Staff';
}

function getAuthenticatedUserName() {
  if (currentUserProfile && currentUserProfile.username) {
    return String(currentUserProfile.username).trim();
  }
  if (firebaseAuth && firebaseAuth.currentUser) {
    const u = firebaseAuth.currentUser;
    if (u.displayName && u.displayName.trim()) return u.displayName.trim();
    if (u.email && u.email.includes('@')) return u.email.split('@')[0];
  }
  return 'User';
}

function getAuthenticatedUserId() {
  if (currentUserProfile && currentUserProfile.uid) {
    return String(currentUserProfile.uid).trim();
  }
  if (firebaseAuth && firebaseAuth.currentUser) {
    return firebaseAuth.currentUser.uid;
  }
  return '';
}

function getAuthenticatedUserRole() {
  return normalizeUserRole(currentUserProfile?.role || 'staff');
}

function isCurrentUserAdmin() {
  return getAuthenticatedUserRole() === 'admin';
}

function canCurrentUserStockInOut() {
  const r = getAuthenticatedUserRole();
  return r === 'admin' || r === 'stock_manager';
}

function canCurrentUserDeleteItems() {
  const r = getAuthenticatedUserRole();
  return r === 'admin' || r === 'stock_manager';
}

function getUserInitials(name) {
  const clean = String(name || 'U').trim();
  const parts = clean.split(/\s+/).filter(Boolean);
  if (parts.length >= 2) {
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
  return clean.slice(0, 2).toUpperCase() || 'US';
}

function applyUserProfileToHeaderAndNav() {
  const name = getAuthenticatedUserName();
  const role = getAuthenticatedUserRole();
  const roleLabel = getRoleDisplayLabel(role);
  const isAdmin = role === 'admin';

  const initEl = document.getElementById('headerUserInitials');
  const nameEl = document.getElementById('headerUserName');
  const roleEl = document.getElementById('headerUserRole');
  if (initEl) initEl.textContent = getUserInitials(name);
  if (nameEl) nameEl.textContent = name;
  if (roleEl) roleEl.textContent = roleLabel;

  const navUsers = document.getElementById('navTabUsers');
  const mobUsers = document.getElementById('mobileNavTabUsers');
  const reqNotifBtn = document.getElementById('userRequestsNotifBtn');
  if (navUsers) navUsers.classList.toggle('hidden', !isAdmin);
  if (mobUsers) mobUsers.classList.toggle('hidden', !isAdmin);
  if (reqNotifBtn) reqNotifBtn.classList.toggle('hidden', !isAdmin);

  if (!isAdmin && currentMainTab === 'users') {
    switchMainTab('catalog');
  }
}

function hideLoginBanners() {
  const alertBox = document.getElementById('loginAlert');
  const infoBox = document.getElementById('loginInfoBanner');
  if (alertBox) alertBox.classList.add('hidden');
  if (infoBox) infoBox.classList.add('hidden');
}

function showLoginAlert(msg, isAmber = false) {
  const alertBox = document.getElementById('loginAlert');
  const alertText = document.getElementById('loginAlertText');
  const infoBox = document.getElementById('loginInfoBanner');
  if (infoBox) infoBox.classList.add('hidden');
  if (!alertBox || !alertText) return;

  alertBox.className = isAmber
    ? 'mb-4 p-3 rounded-xl bg-amber-50 border border-amber-300 text-xs text-amber-900 flex items-start gap-2 font-medium'
    : 'mb-4 p-3 rounded-xl bg-red-50 border border-red-200 text-xs text-red-700 flex items-start gap-2 font-medium';
  alertText.textContent = msg;
  alertBox.classList.remove('hidden');
  lucide.createIcons();
}

function showLoginInfo(msg) {
  const infoBox = document.getElementById('loginInfoBanner');
  const infoText = document.getElementById('loginInfoText');
  const alertBox = document.getElementById('loginAlert');
  if (alertBox) alertBox.classList.add('hidden');
  if (!infoBox || !infoText) return;
  infoText.textContent = msg;
  infoBox.classList.remove('hidden');
  lucide.createIcons();
}

function setWebAuthMode(mode) {
  webAuthMode = mode === 'signup' ? 'signup' : 'signin';
  const isSignUp = webAuthMode === 'signup';

  const tabSignIn = document.getElementById('authTabSignIn');
  const tabSignUp = document.getElementById('authTabSignUp');
  const activeTabCls = 'py-2 rounded-lg text-xs font-bold bg-white text-blue-700 shadow-xs transition-all cursor-pointer';
  const inactiveTabCls = 'py-2 rounded-lg text-xs font-bold text-slate-600 hover:text-slate-900 transition-all cursor-pointer';
  if (tabSignIn) tabSignIn.className = isSignUp ? inactiveTabCls : activeTabCls;
  if (tabSignUp) tabSignUp.className = isSignUp ? activeTabCls : inactiveTabCls;

  const usernameWrap = document.getElementById('signupUsernameWrap');
  const usernameInput = document.getElementById('signupUsername');
  const confirmWrap = document.getElementById('signupConfirmWrap');
  const confirmInput = document.getElementById('signupConfirmPassword');
  const passInput = document.getElementById('loginPassword');
  const submitBtn = document.getElementById('loginSubmitBtn');

  if (usernameWrap) usernameWrap.classList.toggle('hidden', !isSignUp);
  if (usernameInput) usernameInput.required = isSignUp;
  if (confirmWrap) confirmWrap.classList.toggle('hidden', !isSignUp);
  if (confirmInput) confirmInput.required = isSignUp;
  if (passInput) {
    passInput.autocomplete = isSignUp ? 'new-password' : 'current-password';
    passInput.placeholder = isSignUp ? 'Minimum 6 characters' : 'Enter password';
  }
  if (submitBtn) {
    submitBtn.innerHTML = isSignUp
      ? '<span>Create Account &amp; Request Approval</span><i data-lucide="user-plus" class="w-4 h-4"></i>'
      : '<span>Sign In to Dashboard</span><i data-lucide="arrow-right" class="w-4 h-4"></i>';
  }

  hideLoginBanners();
  lucide.createIcons();
}

function openUserApprovedModal(profile) {
  const modal = document.getElementById('userApprovedWelcomeModal');
  if (!modal || !profile) return;
  const nameEl = document.getElementById('approvedWelcomeUsername');
  const roleEl = document.getElementById('approvedWelcomeRole');
  if (nameEl) nameEl.textContent = profile.username || 'User';
  if (roleEl) roleEl.textContent = getRoleDisplayLabel(profile.role);
  modal.classList.remove('hidden');
  lucide.createIcons();
}

function closeUserApprovedModal() {
  const modal = document.getElementById('userApprovedWelcomeModal');
  if (modal) modal.classList.add('hidden');
}

async function loadOrBootstrapWebUserProfile(user) {
  if (!user) return null;
  const isMaster = isMasterAdminEmail(user.email);
  let profile = null;
  try {
    if (firebaseDb) {
      const snap = await firebaseDb.ref(`vijaya_holding/users/${user.uid}`).once('value');
      if (snap.exists()) {
        profile = snap.val();
        if (isMaster && profile && typeof profile === 'object') {
          const needsRepair =
            normalizeUserRole(profile.role) !== 'admin' ||
            profile.active === false ||
            String(profile.status || '').toLowerCase() !== 'approved';
          if (needsRepair) {
            const repairPatch = {
              role: 'admin',
              status: 'approved',
              active: true,
              approval_notified: true,
              updated_at: Date.now(),
            };
            await firebaseDb.ref(`vijaya_holding/users/${user.uid}`).update(repairPatch);
            profile = { ...profile, ...repairPatch };
          }
        }
      } else {
        const now = Date.now();
        const email = String(user.email || '').trim();
        const username = (user.displayName && user.displayName.trim())
          ? user.displayName.trim()
          : (isMaster ? 'Admin' : (email.includes('@') ? email.split('@')[0] : 'Admin'));

        if (isMaster) {
          profile = {
            uid: user.uid,
            username: username,
            email: email,
            role: 'admin',
            status: 'approved',
            active: true,
            approval_notified: true,
            created_at: now,
            updated_at: now,
            created_by: 'System',
            updated_by: 'System',
          };
          await firebaseDb.ref(`vijaya_holding/users/${user.uid}`).set(profile);
        } else {
          // Non-master user exists in Firebase Auth without an RTDB profile yet
          // (e.g., signed up before rules were deployed): submit a pending request automatically.
          const pendingProfile = {
            uid: user.uid,
            username: username,
            email: email,
            role: 'staff',
            status: 'pending',
            active: false,
            approval_notified: false,
            requested_at: now,
            created_at: now,
            updated_at: now,
            created_by: username,
            updated_by: username,
          };
          await firebaseDb.ref(`vijaya_holding/users/${user.uid}`).set(pendingProfile);
          profile = pendingProfile;
        }
      }
    }
  } catch (err) {
    console.warn("Failed to load user profile:", err);
  }

  if (!profile || typeof profile !== 'object') {
    if (isMaster) {
      return {
        uid: user.uid,
        username: (user.displayName && user.displayName.trim()) ? user.displayName.trim() : 'Admin',
        email: String(user.email || MASTER_ADMIN_EMAIL).trim(),
        role: 'admin',
        active: true,
        status: 'approved',
        approval_notified: true,
      };
    }
    return null;
  }

  const active = profile.active !== false;
  const rawStatus = String(profile.status || (active ? 'approved' : 'pending')).trim().toLowerCase();
  const approvalNotified = profile.approval_notified === undefined ? true : Boolean(profile.approval_notified);

  return {
    uid: String(profile.uid || user.uid).trim(),
    username: String(profile.username || profile.user_name || profile.name || user.email?.split('@')[0] || 'User').trim(),
    email: String(profile.email || user.email || '').trim(),
    role: isMaster ? 'admin' : normalizeUserRole(profile.role),
    active: isMaster ? true : active,
    status: isMaster ? 'approved' : (rawStatus || 'approved'),
    approval_notified: isMaster ? true : approvalNotified,
  };
}

function updatePendingUserBadges(pendingCount, managedCount) {
  const countBadge = document.getElementById('navUsersCount');
  if (countBadge) countBadge.textContent = String(managedCount);

  const navPending = document.getElementById('navUsersPendingBadge');
  const mobPending = document.getElementById('mobileNavUsersPendingBadge');
  const headerNotifBtn = document.getElementById('userRequestsNotifBtn');
  const headerNotifCount = document.getElementById('userRequestsNotifCount');

  const hasPending = pendingCount > 0;
  if (navPending) {
    navPending.textContent = String(pendingCount);
    navPending.classList.toggle('hidden', !hasPending);
  }
  if (mobPending) {
    mobPending.textContent = String(pendingCount);
    mobPending.classList.toggle('hidden', !hasPending);
  }
  if (headerNotifCount) {
    headerNotifCount.textContent = String(pendingCount);
    headerNotifCount.classList.toggle('hidden', !hasPending);
  }
  if (headerNotifBtn) {
    headerNotifBtn.classList.toggle('text-amber-600', hasPending);
    headerNotifBtn.classList.toggle('bg-amber-50', hasPending);
    headerNotifBtn.classList.toggle('text-slate-500', !hasPending);
  }
}

function getPendingSignupUsers() {
  if (!isCurrentUserAdmin()) return [];
  return allUsersList
    .filter((u) => u.status === 'pending')
    .sort((a, b) => (b.requested_at || b.created_at || 0) - (a.requested_at || a.created_at || 0));
}

function processUsersSnapshotData(val) {
  const list = [];
  if (val && typeof val === 'object') {
    Object.entries(val).forEach(([uid, u]) => {
      if (u && typeof u === 'object') {
        const active = u.active !== false;
        const status = String(u.status || (active ? 'approved' : 'disabled')).trim().toLowerCase();
        list.push({
          uid: String(u.uid || uid),
          username: String(u.username || u.name || 'User').trim(),
          email: String(u.email || '').trim(),
          role: normalizeUserRole(u.role),
          active: active,
          status: status,
          approval_notified: u.approval_notified === undefined ? true : Boolean(u.approval_notified),
          requested_at: u.requested_at || u.created_at || 0,
          created_at: u.created_at || 0,
          updated_at: u.updated_at || 0,
        });
      }
    });
  }
  list.sort((a, b) => a.username.localeCompare(b.username));
  allUsersList = list;

  const pendingUsers = list.filter((u) => u.status === 'pending');
  const managedUsers = list.filter((u) => u.status !== 'pending');

  if (usersInitialLoadDone) {
    pendingUsers.forEach((pu) => {
      if (!knownPendingUserIds.has(pu.uid)) {
        showToast(`New user signup request: ${pu.username} (${pu.email})`, 'info');
      }
    });
  }
  knownPendingUserIds = new Set(pendingUsers.map((u) => u.uid));
  usersInitialLoadDone = true;

  updatePendingUserBadges(pendingUsers.length, managedUsers.length);
  renderPendingUserRequests();
  if (typeof updateApprovalNotifications === 'function') {
    updateApprovalNotifications();
  }
  if (currentMainTab === 'users') {
    renderUsersTable();
  }
}

function attachUsersListener() {
  if (!firebaseDb || !isCurrentUserAdmin() || usersListenerAttached) return;
  usersListenerAttached = true;
  firebaseDb.ref('vijaya_holding/users').on(
    'value',
    (snap) => {
      processUsersSnapshotData(snap.val());
    },
    async (err) => {
      console.error("Failed to listen to vijaya_holding/users:", err);
      usersListenerAttached = false;
      // Fallback REST read in case SDK listener hit a transient auth race
      try {
        const res = await rtdbFetch('/vijaya_holding/users.json');
        if (res.ok) {
          const data = await res.json();
          processUsersSnapshotData(data);
          return;
        }
      } catch (_) {}
      showToast(
        "Unable to read user signup requests. Please deploy database.rules.json (firebase deploy --only database).",
        "error"
      );
    }
  );
}

function detachRealtimeListeners() {
  if (!firebaseDb) return;
  try {
    const path = window.currentDbPath || 'vijaya_holding/items';
    firebaseDb.ref(path).off();
    firebaseDb.ref('vijaya_holding/activity_logs').off();
    firebaseDb.ref('vijaya_holding/stock_logs').off();
    firebaseDb.ref('vijaya_holding/users').off();
    firebaseDb.ref('.info/connected').off();
  } catch (e) {
    console.warn("Error detaching RTDB listeners:", e);
  }
  realtimeListenersAttached = false;
  usersListenerAttached = false;
  usersInitialLoadDone = false;
  knownPendingUserIds = new Set();
  dashboardInitializedForUid = null;
}

async function completeDashboardLogin(user, options = {}) {
  const profile = await loadOrBootstrapWebUserProfile(user);
  if (!profile) {
    try { await firebaseAuth.signOut(); } catch (_) {}
    currentUserProfile = null;
    detachRealtimeListeners();
    showLogin();
    showLoginAlert("No Wijaya Holding account profile found for this email. Please Sign Up or contact your Administrator.", false);
    return false;
  }

  if (profile.status === 'pending') {
    try { await firebaseAuth.signOut(); } catch (_) {}
    currentUserProfile = null;
    detachRealtimeListeners();
    showLogin();
    showLoginAlert("Your signup request is still waiting for Admin approval. You will be notified once your account is approved.", true);
    return false;
  }

  if (profile.status === 'rejected') {
    try { await firebaseAuth.signOut(); } catch (_) {}
    currentUserProfile = null;
    detachRealtimeListeners();
    showLogin();
    showLoginAlert("Your signup request was declined by the Administrator. Please contact your Admin for assistance.", false);
    return false;
  }

  if (!profile.active) {
    try { await firebaseAuth.signOut(); } catch (_) {}
    currentUserProfile = null;
    detachRealtimeListeners();
    showLogin();
    showLoginAlert("Your account has been disabled. Please contact your Administrator.", false);
    return false;
  }

  const justApproved = profile.status === 'approved' && profile.active && profile.approval_notified === false;

  currentUserProfile = profile;
  dashboardInitializedForUid = user.uid;
  applyUserProfileToHeaderAndNav();
  showDashboard();
  if (profile.role === 'admin') {
    attachUsersListener();
  }

  if (justApproved) {
    currentUserProfile.approval_notified = true;
    try {
      if (firebaseDb) {
        await firebaseDb.ref(`vijaya_holding/users/${user.uid}/approval_notified`).set(true);
      }
    } catch (e) {
      console.warn("Failed to mark approval_notified:", e);
    }
    openUserApprovedModal(profile);
  } else if (options.showSignInToast) {
    showToast(`Signed in as ${profile.username} (${getRoleDisplayLabel(profile.role)})`, "success");
  }

  return true;
}

function checkAuthOnLoad() {
  if (!firebaseAuth) {
    showLogin();
    return;
  }

  firebaseAuth.onAuthStateChanged(async (user) => {
    if (isProcessingSelfSignup || isHandlingManualLogin) {
      return;
    }

    if (user && !user.isAnonymous) {
      if (dashboardInitializedForUid !== user.uid) {
        await completeDashboardLogin(user, { showSignInToast: false });
      }
    } else {
      currentUserProfile = null;
      allUsersList = [];
      detachRealtimeListeners();
      showLogin();
    }
  });
}

function showLogin() {
  document.getElementById('loginView').classList.remove('hidden');
  document.getElementById('dashboardView').classList.add('hidden');
  lucide.createIcons();
}

function showDashboard() {
  document.getElementById('loginView').classList.add('hidden');
  document.getElementById('dashboardView').classList.remove('hidden');
  switchViewMode(currentViewMode);
  lucide.createIcons();
  initFirebaseListener();
}

async function handleAuthFormSubmit(e) {
  if (webAuthMode === 'signup') {
    await handleWebSignUp(e);
  } else {
    await handleLogin(e);
  }
}

async function handleWebSignUp(e) {
  e.preventDefault();
  const usernameInput = document.getElementById('signupUsername');
  const emailInput = document.getElementById('loginEmail');
  const passInput = document.getElementById('loginPassword');
  const confirmInput = document.getElementById('signupConfirmPassword');
  const submitBtn = document.getElementById('loginSubmitBtn');

  const username = (usernameInput ? usernameInput.value : '').trim();
  const email = (emailInput ? emailInput.value : '').trim();
  const pass = passInput ? passInput.value : '';
  const confirmPass = confirmInput ? confirmInput.value : '';

  if (!firebaseAuth || !firebaseDb) {
    showLoginAlert("Firebase SDK failed to load. Please refresh the page.", false);
    return;
  }

  if (!username) {
    showLoginAlert("Please enter your Username.", false);
    return;
  }
  if (!email || !email.includes('@')) {
    showLoginAlert("Please enter a valid Email Address.", false);
    return;
  }
  if (pass.length < 6) {
    showLoginAlert("Password must be at least 6 characters.", false);
    return;
  }
  if (pass !== confirmPass) {
    showLoginAlert("Passwords do not match.", false);
    return;
  }

  hideLoginBanners();
  isProcessingSelfSignup = true;
  if (submitBtn) {
    submitBtn.disabled = true;
    submitBtn.innerHTML = '<span>Submitting signup request...</span>';
  }

  try {
    const cred = await firebaseAuth.createUserWithEmailAndPassword(email, pass);
    try {
      await cred.user.updateProfile({ displayName: username });
    } catch (_) {}

    const now = Date.now();
    const isMaster = isMasterAdminEmail(email);
    const userPayload = {
      uid: cred.user.uid,
      username: username,
      email: email,
      role: isMaster ? 'admin' : 'staff',
      status: isMaster ? 'approved' : 'pending',
      active: isMaster,
      approval_notified: isMaster,
      requested_at: now,
      created_at: now,
      updated_at: now,
      created_by: username,
      updated_by: username,
    };

    await firebaseDb.ref(`vijaya_holding/users/${cred.user.uid}`).set(userPayload);

    if (passInput) passInput.value = '';
    if (confirmInput) confirmInput.value = '';
    if (usernameInput) usernameInput.value = '';

    if (isMaster) {
      isProcessingSelfSignup = false;
      await completeDashboardLogin(cred.user, { showSignInToast: true });
      return;
    }

    try {
      await firebaseAuth.signOut();
    } catch (_) {}

    setWebAuthMode('signin');
    if (emailInput) emailInput.value = email;
    showLoginInfo("Signup request sent! Waiting for Admin approval. You will be notified on your first login once the Admin approves your account.");
  } catch (err) {
    let msg = "Sign up failed. Please try again.";
    if (err && err.code === 'auth/email-already-in-use') {
      msg = "This email is already registered. Please switch to Sign In.";
    } else if (err && err.code === 'auth/invalid-email') {
      msg = "Please enter a valid email address.";
    } else if (err && err.code === 'auth/weak-password') {
      msg = "Password is too weak. Use at least 6 characters.";
    } else if (err && err.code === 'auth/operation-not-allowed') {
      msg = "Email/Password sign-up is not enabled in Firebase Console yet.";
    } else if (err && err.code === 'auth/network-request-failed') {
      msg = "Network error. Please check your internet connection.";
    } else if (err && err.message) {
      msg = err.message;
    }
    showLoginAlert(msg, false);
  } finally {
    isProcessingSelfSignup = false;
    if (submitBtn) {
      submitBtn.disabled = false;
      submitBtn.innerHTML = webAuthMode === 'signup'
        ? '<span>Create Account &amp; Request Approval</span><i data-lucide="user-plus" class="w-4 h-4"></i>'
        : '<span>Sign In to Dashboard</span><i data-lucide="arrow-right" class="w-4 h-4"></i>';
      lucide.createIcons();
    }
  }
}

async function handleLogin(e) {
  e.preventDefault();
  const emailInput = document.getElementById('loginEmail');
  const passInput = document.getElementById('loginPassword');
  const submitBtn = document.getElementById('loginSubmitBtn');

  const email = (emailInput ? emailInput.value : '').trim();
  const pass = passInput ? passInput.value : '';

  if (!firebaseAuth) {
    showLoginAlert("Firebase Authentication SDK failed to load. Please refresh.", false);
    return;
  }

  hideLoginBanners();
  isHandlingManualLogin = true;
  if (submitBtn) {
    submitBtn.disabled = true;
    submitBtn.innerHTML = '<span>Signing in...</span>';
  }

  try {
    const cred = await firebaseAuth.signInWithEmailAndPassword(email, pass);
    if (passInput) passInput.value = '';
    await completeDashboardLogin(cred.user, { showSignInToast: true });
  } catch (err) {
    let msg = "Invalid email or password. Please check your credentials.";
    if (err && err.code === 'auth/too-many-requests') {
      msg = "Too many failed attempts. Please wait a moment and try again.";
    } else if (err && err.code === 'auth/network-request-failed') {
      msg = "Network error. Please check your internet connection.";
    } else if (err && err.code === 'auth/user-disabled') {
      msg = "This account has been disabled.";
    } else if (err && err.code === 'auth/operation-not-allowed') {
      msg = "Email/Password sign-in is not enabled in Firebase Console yet.";
    }
    showLoginAlert(msg, false);
  } finally {
    isHandlingManualLogin = false;
    if (submitBtn) {
      submitBtn.disabled = false;
      submitBtn.innerHTML = webAuthMode === 'signup'
        ? '<span>Create Account &amp; Request Approval</span><i data-lucide="user-plus" class="w-4 h-4"></i>'
        : '<span>Sign In to Dashboard</span><i data-lucide="arrow-right" class="w-4 h-4"></i>';
      lucide.createIcons();
    }
  }
}

async function handleLogout() {
  if (confirm("Are you sure you want to sign out from Wijaya Holding Dashboard?")) {
    detachRealtimeListeners();
    currentUserProfile = null;
    allUsersList = [];
    try {
      if (firebaseAuth) {
        await firebaseAuth.signOut();
      }
    } catch (e) {
      console.warn("Sign out notice:", e);
    }
    localStorage.removeItem('wijaya_dashboard_auth');
    showLogin();
    showToast("Signed out successfully", "info");
  }
}

function togglePasswordVisibility() {
  const input = document.getElementById('loginPassword');
  const eyeIcon = document.getElementById('eyeIcon');
  if (input.type === 'password') {
    input.type = 'text';
    eyeIcon.setAttribute('data-lucide', 'eye-off');
  } else {
    input.type = 'password';
    eyeIcon.setAttribute('data-lucide', 'eye');
  }
  lucide.createIcons();
}

// --------------------------------------------------------------------------
// ADMIN-ONLY USER MANAGEMENT UI & CRUD (INCLUDING SELF-SIGNUP APPROVALS)
// --------------------------------------------------------------------------
function renderPendingUserRequests() {
  const section = document.getElementById('pendingUserRequestsSection');
  const listEl = document.getElementById('pendingUserRequestsList');
  const countEl = document.getElementById('pendingUserRequestsCount');
  if (!section || !listEl) return;

  if (!isCurrentUserAdmin()) {
    section.classList.add('hidden');
    return;
  }

  const pendingUsers = allUsersList
    .filter((u) => u.status === 'pending')
    .sort((a, b) => (b.requested_at || b.created_at || 0) - (a.requested_at || a.created_at || 0));

  if (countEl) countEl.textContent = String(pendingUsers.length);

  if (pendingUsers.length === 0) {
    section.classList.add('hidden');
    listEl.innerHTML = '';
    return;
  }

  section.classList.remove('hidden');

  let html = '';
  pendingUsers.forEach((u) => {
    const safeUidAttr = escapeHtml(u.uid).replace(/'/g, "\\'");
    const safeUidId = encodeURIComponent(u.uid);
    const reqTimeStr = u.requested_at
      ? new Date(u.requested_at).toLocaleString()
      : 'Just now';

    html += `
      <div class="bg-white border border-amber-200 rounded-xl p-3.5 sm:p-4 flex flex-col lg:flex-row lg:items-center justify-between gap-3 shadow-xs">
        <div class="flex items-center gap-3 min-w-0">
          <div class="w-10 h-10 rounded-full bg-amber-100 border border-amber-300 text-amber-800 font-bold text-xs flex items-center justify-center shrink-0">
            ${escapeHtml(getUserInitials(u.username))}
          </div>
          <div class="min-w-0">
            <div class="flex items-center gap-2 flex-wrap">
              <span class="text-sm font-bold text-slate-900 truncate">${escapeHtml(u.username)}</span>
              <span class="text-[10px] font-bold uppercase px-2 py-0.5 rounded-full bg-amber-100 text-amber-800 border border-amber-200">Pending Approval</span>
            </div>
            <div class="text-xs text-slate-600 truncate">${escapeHtml(u.email)}</div>
            <div class="text-[11px] text-slate-400 mt-0.5">Requested: ${escapeHtml(reqTimeStr)}</div>
          </div>
        </div>

        <div class="flex flex-col sm:flex-row sm:items-center gap-2 shrink-0">
          <div class="flex items-center gap-1.5">
            <label for="pendingRole_${safeUidId}" class="text-[11px] font-bold text-slate-500">Role:</label>
            <select
              id="pendingRole_${safeUidId}"
              class="px-2.5 py-2 bg-slate-50 border border-slate-200 rounded-lg text-xs font-semibold text-slate-800 focus:bg-white focus:outline-none focus:ring-2 focus:ring-blue-500/20"
            >
              <option value="staff" selected>Staff</option>
              <option value="stock_manager">Stock Manager</option>
              <option value="admin">Admin</option>
            </select>
          </div>
          <div class="flex items-center gap-2">
            <button
              type="button"
              onclick="approvePendingUser('${safeUidAttr}')"
              class="inline-flex items-center justify-center gap-1.5 px-3.5 py-2 rounded-lg text-xs font-bold bg-emerald-600 hover:bg-emerald-700 text-white shadow-xs transition-colors cursor-pointer"
            >
              <i data-lucide="check-circle-2" class="w-3.5 h-3.5"></i>
              <span>Approve &amp; Add</span>
            </button>
            <button
              type="button"
              onclick="rejectPendingUser('${safeUidAttr}')"
              class="inline-flex items-center justify-center gap-1 px-3 py-2 rounded-lg text-xs font-semibold text-red-700 bg-red-50 hover:bg-red-100 border border-red-200 transition-colors cursor-pointer"
            >
              <i data-lucide="x-circle" class="w-3.5 h-3.5"></i>
              <span>Reject</span>
            </button>
          </div>
        </div>
      </div>
    `;
  });

  listEl.innerHTML = html;
  lucide.createIcons();
}

async function approvePendingUser(uid, roleSelectId) {
  if (!isCurrentUserAdmin() || !firebaseDb) {
    showToast("Permission denied: Admin only.", "error");
    return;
  }
  const user = allUsersList.find((u) => u.uid === uid);
  if (!user) return;

  const targetSelectId = roleSelectId || `pendingRole_${encodeURIComponent(uid)}`;
  const roleSelect =
    document.getElementById(targetSelectId) ||
    document.getElementById(`pendingRole_${encodeURIComponent(uid)}`) ||
    document.getElementById(`modalPendingRole_${encodeURIComponent(uid)}`);
  const selectedRole = normalizeUserRole(roleSelect ? roleSelect.value : 'staff');
  const now = Date.now();
  const actorName = getAuthenticatedUserName();
  const actorUid = getAuthenticatedUserId();

  try {
    await firebaseDb.ref(`vijaya_holding/users/${uid}`).update({
      role: selectedRole,
      status: 'approved',
      active: true,
      approval_notified: false,
      approved_by: actorName,
      approved_by_uid: actorUid,
      approved_at: now,
      updated_at: now,
      updated_by: actorName,
      updated_by_uid: actorUid,
    });
    showToast(`Approved "${user.username}" as ${getRoleDisplayLabel(selectedRole)}! They will be notified on login.`, "success");
  } catch (err) {
    console.error("Approve user failed:", err);
    showToast(err?.message || "Failed to approve user.", "error");
  }
}

async function rejectPendingUser(uid) {
  if (!isCurrentUserAdmin() || !firebaseDb) {
    showToast("Permission denied: Admin only.", "error");
    return;
  }
  const user = allUsersList.find((u) => u.uid === uid);
  if (!user) return;

  if (!confirm(`Reject signup request from "${user.username}" (${user.email})?`)) {
    return;
  }

  const now = Date.now();
  const actorName = getAuthenticatedUserName();
  const actorUid = getAuthenticatedUserId();

  try {
    await firebaseDb.ref(`vijaya_holding/users/${uid}`).update({
      status: 'rejected',
      active: false,
      rejected_by: actorName,
      rejected_by_uid: actorUid,
      rejected_at: now,
      updated_at: now,
      updated_by: actorName,
      updated_by_uid: actorUid,
    });
    showToast(`Declined signup request for "${user.username}".`, "info");
  } catch (err) {
    console.error("Reject user failed:", err);
    showToast(err?.message || "Failed to reject user request.", "error");
  }
}

function renderUsersTable() {
  renderPendingUserRequests();

  const tbody = document.getElementById('usersTableBody');
  if (!tbody) return;

  if (!isCurrentUserAdmin()) {
    tbody.innerHTML = `<tr><td colspan="5" class="text-center py-8 text-red-500 font-semibold">Admin access required.</td></tr>`;
    return;
  }

  const query = (document.getElementById('usersSearchInput')?.value || '').trim().toLowerCase();
  const roleFilter = document.getElementById('usersRoleFilter')?.value || 'ALL';

  const filtered = allUsersList.filter((u) => {
    if (u.status === 'pending') return false;
    if (roleFilter !== 'ALL' && u.role !== roleFilter) return false;
    if (query) {
      const hay = `${u.username} ${u.email} ${getRoleDisplayLabel(u.role)} ${u.status}`.toLowerCase();
      if (!hay.includes(query)) return false;
    }
    return true;
  });

  if (filtered.length === 0) {
    tbody.innerHTML = `<tr><td colspan="5" class="text-center py-8 text-slate-400">No matching users found.</td></tr>`;
    return;
  }

  const myUid = getAuthenticatedUserId();
  let html = '';
  filtered.forEach((u) => {
    const isMe = u.uid === myUid;
    const roleBadge = u.role === 'admin'
      ? `<span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-purple-100 text-purple-800 border border-purple-200">Admin</span>`
      : (u.role === 'stock_manager'
          ? `<span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-blue-100 text-blue-800 border border-blue-200">Stock Manager</span>`
          : `<span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-slate-100 text-slate-700 border border-slate-200">Staff</span>`);

    const statusBadge = u.active
      ? `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-emerald-50 text-emerald-700 border border-emerald-200"><span class="w-1.5 h-1.5 rounded-full bg-emerald-500"></span>Active</span>`
      : (u.status === 'rejected'
          ? `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-rose-50 text-rose-700 border border-rose-200"><span class="w-1.5 h-1.5 rounded-full bg-rose-500"></span>Rejected</span>`
          : `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-bold bg-red-50 text-red-700 border border-red-200"><span class="w-1.5 h-1.5 rounded-full bg-red-500"></span>Disabled</span>`);

    const safeUid = escapeHtml(u.uid).replace(/'/g, "\\'");
    html += `
      <tr class="hover:bg-slate-50/80 transition-colors">
        <td class="py-3 px-4">
          <div class="flex items-center gap-2.5">
            <div class="w-8 h-8 rounded-full bg-blue-50 border border-blue-200 text-blue-700 font-bold text-xs flex items-center justify-center shrink-0">
              ${escapeHtml(getUserInitials(u.username))}
            </div>
            <div class="min-w-0">
              <div class="font-bold text-slate-900 flex items-center gap-1.5">
                <span>${escapeHtml(u.username)}</span>
                ${isMe ? '<span class="text-[10px] px-1.5 py-0.2 rounded bg-blue-100 text-blue-700 font-bold">You</span>' : ''}
              </div>
              <div class="text-[10px] font-mono text-slate-400 truncate max-w-[160px]">${escapeHtml(u.uid)}</div>
            </div>
          </div>
        </td>
        <td class="py-3 px-4 font-medium text-slate-700">${escapeHtml(u.email)}</td>
        <td class="py-3 px-3 whitespace-nowrap">${roleBadge}</td>
        <td class="py-3 px-3 whitespace-nowrap">${statusBadge}</td>
        <td class="py-3 px-4 text-right whitespace-nowrap">
          <button
            type="button"
            onclick="openEditUserModal('${safeUid}')"
            class="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-semibold text-blue-700 bg-blue-50 hover:bg-blue-100 border border-blue-200 cursor-pointer"
          >
            <i data-lucide="edit-3" class="w-3.5 h-3.5"></i>
            <span>Edit</span>
          </button>
        </td>
      </tr>
    `;
  });

  tbody.innerHTML = html;
  lucide.createIcons();
}

function openAddUserModal() {
  if (!isCurrentUserAdmin()) {
    showToast("Permission denied: Admin only.", "error");
    return;
  }
  document.getElementById('userModalUid').value = '';
  document.getElementById('userModalTitle').textContent = 'Add New User';
  document.getElementById('userModalSubtitle').textContent = 'Create a Firebase Auth account for Web & Mobile login';
  document.getElementById('userModalUsername').value = '';
  const emailEl = document.getElementById('userModalEmail');
  emailEl.value = '';
  emailEl.disabled = false;
  const passWrap = document.getElementById('userModalPasswordWrap');
  const passEl = document.getElementById('userModalPassword');
  if (passWrap) passWrap.classList.remove('hidden');
  if (passEl) {
    passEl.value = '';
    passEl.required = true;
  }
  document.getElementById('userModalRole').value = 'staff';
  document.getElementById('userModalActive').checked = true;
  document.getElementById('userModalActiveWrap').classList.add('hidden');
  document.getElementById('userModalResetPassWrap').classList.add('hidden');
  document.getElementById('userModalAlert').classList.add('hidden');
  document.getElementById('userModalSubmitBtn').textContent = 'Create User';
  document.getElementById('userManagementModal').classList.remove('hidden');
  lucide.createIcons();
}

function openEditUserModal(uid) {
  if (!isCurrentUserAdmin()) {
    showToast("Permission denied: Admin only.", "error");
    return;
  }
  const user = allUsersList.find((u) => u.uid === uid);
  if (!user) return;

  document.getElementById('userModalUid').value = user.uid;
  document.getElementById('userModalTitle').textContent = 'Edit User Account';
  document.getElementById('userModalSubtitle').textContent = `Manage username, role, and access for ${user.username}`;
  document.getElementById('userModalUsername').value = user.username;
  const emailEl = document.getElementById('userModalEmail');
  emailEl.value = user.email;
  emailEl.disabled = true;
  const passWrap = document.getElementById('userModalPasswordWrap');
  const passEl = document.getElementById('userModalPassword');
  if (passWrap) passWrap.classList.add('hidden');
  if (passEl) {
    passEl.value = '';
    passEl.required = false;
  }
  document.getElementById('userModalRole').value = user.role;
  document.getElementById('userModalActive').checked = user.active !== false;
  document.getElementById('userModalActiveWrap').classList.remove('hidden');
  document.getElementById('userModalResetPassWrap').classList.remove('hidden');
  document.getElementById('userModalAlert').classList.add('hidden');
  document.getElementById('userModalSubmitBtn').textContent = 'Save Changes';
  document.getElementById('userManagementModal').classList.remove('hidden');
  lucide.createIcons();
}

function closeUserModal() {
  const modal = document.getElementById('userManagementModal');
  if (modal) modal.classList.add('hidden');
}

function getSecondaryFirebaseAuth() {
  if (!secondaryAuthApp) {
    const existing = firebase.apps.find((a) => a.name === 'wijayaUserCreator');
    secondaryAuthApp = existing || firebase.initializeApp(firebaseConfig, 'wijayaUserCreator');
  }
  return secondaryAuthApp.auth();
}

async function saveUserAccount(e) {
  e.preventDefault();
  if (!isCurrentUserAdmin()) {
    showToast("Permission denied: Admin only.", "error");
    return;
  }

  const uid = (document.getElementById('userModalUid').value || '').trim();
  const username = (document.getElementById('userModalUsername').value || '').trim();
  const email = (document.getElementById('userModalEmail').value || '').trim();
  const password = document.getElementById('userModalPassword').value || '';
  const role = normalizeUserRole(document.getElementById('userModalRole').value);
  const active = Boolean(document.getElementById('userModalActive').checked);
  const alertEl = document.getElementById('userModalAlert');
  const submitBtn = document.getElementById('userModalSubmitBtn');

  const showErr = (msg) => {
    if (alertEl) {
      alertEl.textContent = msg;
      alertEl.classList.remove('hidden');
    }
  };

  if (alertEl) alertEl.classList.add('hidden');
  if (!username) return showErr("Username is required.");
  if (!email) return showErr("Email address is required.");

  // Check duplicate username (case-insensitive)
  const dupName = allUsersList.find(
    (u) => u.uid !== uid && u.username.toLowerCase() === username.toLowerCase()
  );
  if (dupName) {
    return showErr(`Username "${username}" is already in use by another account.`);
  }

  // Prevent Admin from locking themselves out
  if (uid && uid === getAuthenticatedUserId()) {
    if (!active) return showErr("You cannot disable your own active Admin account.");
    if (role !== 'admin') return showErr("You cannot remove Admin role from your own account.");
  }

  if (submitBtn) {
    submitBtn.disabled = true;
    submitBtn.textContent = uid ? 'Saving...' : 'Creating...';
  }

  try {
    const now = Date.now();
    const actorName = getAuthenticatedUserName();
    const actorUid = getAuthenticatedUserId();

    if (!uid) {
      // CREATE NEW USER via secondary Firebase App instance so Admin remains signed in
      if (password.length < 6) {
        showErr("Password must be at least 6 characters.");
        return;
      }
      const secondaryAuth = getSecondaryFirebaseAuth();
      const cred = await secondaryAuth.createUserWithEmailAndPassword(email, password);
      const newUid = cred.user.uid;
      try {
        await cred.user.updateProfile({ displayName: username });
      } catch (_) {}
      try {
        await secondaryAuth.signOut();
      } catch (_) {}

      const userPayload = {
        uid: newUid,
        username: username,
        email: email,
        role: role,
        status: 'approved',
        active: true,
        approval_notified: true,
        created_at: now,
        updated_at: now,
        created_by: actorName,
        created_by_uid: actorUid,
        updated_by: actorName,
        updated_by_uid: actorUid,
      };
      await firebaseDb.ref(`vijaya_holding/users/${newUid}`).set(userPayload);
      showToast(`User "${username}" (${getRoleDisplayLabel(role)}) created successfully!`, "success");
      closeUserModal();
    } else {
      // EDIT EXISTING USER profile in RTDB
      const existing = allUsersList.find((u) => u.uid === uid);
      const patch = {
        username: username,
        role: role,
        active: active,
        updated_at: now,
        updated_by: actorName,
        updated_by_uid: actorUid,
      };
      if (active) {
        patch.status = 'approved';
        if (existing && (existing.status === 'pending' || existing.status === 'rejected')) {
          patch.approval_notified = false;
        }
      }
      await firebaseDb.ref(`vijaya_holding/users/${uid}`).update(patch);

      if (uid === getAuthenticatedUserId() && currentUserProfile) {
        currentUserProfile.username = username;
        currentUserProfile.role = role;
        applyUserProfileToHeaderAndNav();
      }
      showToast(`User "${username}" updated successfully!`, "success");
      closeUserModal();
    }
  } catch (err) {
    let msg = err?.message || "Failed to save user account.";
    if (err?.code === 'auth/email-already-in-use') {
      msg = "This email address is already registered in Firebase Auth.";
    } else if (err?.code === 'auth/invalid-email') {
      msg = "Please enter a valid email address.";
    } else if (err?.code === 'auth/weak-password') {
      msg = "Password is too weak. Use at least 6 characters.";
    }
    showErr(msg);
  } finally {
    if (submitBtn) {
      submitBtn.disabled = false;
      submitBtn.textContent = uid ? 'Save Changes' : 'Create User';
    }
  }
}

async function sendUserPasswordReset() {
  if (!isCurrentUserAdmin() || !firebaseAuth) return;
  const email = (document.getElementById('userModalEmail')?.value || '').trim();
  if (!email) return;
  try {
    await firebaseAuth.sendPasswordResetEmail(email);
    showToast(`Password reset email sent to ${email}`, "success");
  } catch (err) {
    showToast(err?.message || "Failed to send password reset email", "error");
  }
}

// --------------------------------------------------------------------------
// FIREBASE RTDB REALTIME LISTENER
// --------------------------------------------------------------------------
// --------------------------------------------------------------------------
// SAFE LOCAL STORAGE CACHING (Protects against 5MB QuotaExceededError)
// --------------------------------------------------------------------------
function safeCacheItems(items) {
  try {
    if (!Array.isArray(items)) return;
    // Strip out large Base64 photo_url strings so metadata always fits inside 5MB quota
    const light = items.map((it) => {
      const clone = { ...it };
      if (clone.photo_url && clone.photo_url.length > 300) {
        delete clone.photo_url;
      }
      return clone;
    });
    localStorage.setItem('wijaya_cached_items', JSON.stringify(light));
  } catch (e) {
    console.warn("Storage quota exceeded or storage disabled:", e);
  }
}

// --------------------------------------------------------------------------
// FIREBASE RTDB DATA ENGINE WITH REAL-TIME SYNC & SHALLOW COUNT
// --------------------------------------------------------------------------
let totalDbCount = 0;          // Total number of items in RTDB
let allItemsLoaded = false;    // True when initial load completed
let realtimeListenersAttached = false;

async function fetchTotalDatabaseCount() {
  const paths = [
    '/vijaya_holding/items.json',
    '/wijaya_holding/items.json'
  ];

  for (const path of paths) {
    try {
      const res = await rtdbFetch(path, {}, { shallow: 'true' });
      if (res.ok) {
        const data = await res.json();
        if (data && typeof data === 'object') {
          const count = Object.keys(data).length;
          if (count > 0 || path.includes('vijaya_holding')) {
            totalDbCount = count;
            updateTotalCountBadges(count);
            return count;
          }
        }
      }
    } catch (e) {
      console.warn("Shallow count fetch notice:", e);
    }
  }
  totalDbCount = allItems.length;
  updateTotalCountBadges(totalDbCount);
  return totalDbCount;
}

function updateTotalCountBadges(count) {
  const num = Number(count || 0);
  const formatted = num.toLocaleString();

  const elStat = document.getElementById('statTotalItems');
  if (elStat) elStat.textContent = formatted;

  const elFilter = document.getElementById('totalItemsCount');
  if (elFilter) elFilter.textContent = formatted;

  const elPag = document.getElementById('paginationDbTotalText');
  if (elPag) elPag.textContent = formatted;

  const badge = document.getElementById('catalogCountBadge');
  if (badge) {
    badge.textContent = `${formatted} in DB`;
    badge.classList.remove('hidden');
  }
}

function setupRealtimeItemListeners() {
  if (!firebaseDb || realtimeListenersAttached) return;
  realtimeListenersAttached = true;
  const path = window.currentDbPath || 'vijaya_holding/items';
  const ref = firebaseDb.ref(path);

  // Listen for newly added items from mobile app
  ref.on('child_added', (snapshot) => {
    const item = snapshot.val();
    if (item && typeof item === 'object') {
      const key = snapshot.key;
      const existingIdx = allItems.findIndex((it) => it._key === key);
      if (existingIdx === -1 && allItemsLoaded) {
        const newItem = { ...item, _key: key };
        allItems.unshift(newItem);
        totalDbCount = Math.max(totalDbCount, allItems.length);
        updateTotalCountBadges(totalDbCount);
        safeCacheItems(allItems);
        populateCategoryDropdown();
        applyFilters(false);
        computeActivityData();
        if (currentMainTab === 'activity') renderActivityView();
        if (isItemApprovalPending(newItem)) {
          const c = (newItem.admin_approval_comment || '').trim();
          showToast(
            `Admin Approval Needed: "${newItem.item_name || 'Item'}"${c ? ` — ${c}` : ''}`,
            "info"
          );
        } else {
          showToast(`New item synced from app: "${newItem.item_name || 'Item'}"`, "info");
        }
      }
    }
  });

  // Listen for updated items from mobile app
  ref.on('child_changed', (snapshot) => {
    const item = snapshot.val();
    if (item && typeof item === 'object') {
      const key = snapshot.key;
      const idx = allItems.findIndex((it) => it._key === key);
      if (idx !== -1) {
        const wasPending = isItemApprovalPending(allItems[idx]);
        allItems[idx] = { ...allItems[idx], ...item, _key: key };
        const isNowPending = isItemApprovalPending(allItems[idx]);
        safeCacheItems(allItems);
        applyFilters(false);
        computeActivityData();
        if (currentMainTab === 'activity') renderActivityView();
        if (!wasPending && isNowPending) {
          const c = (allItems[idx].admin_approval_comment || '').trim();
          showToast(
            `Admin Approval Needed: "${allItems[idx].item_name || 'Item'}"${c ? ` — ${c}` : ''}`,
            "info"
          );
        }
      }
    }
  });

  // Listen for removed items
  ref.on('child_removed', (snapshot) => {
    const key = snapshot.key;
    const idx = allItems.findIndex((it) => it._key === key);
    if (idx !== -1) {
      allItems.splice(idx, 1);
      totalDbCount = Math.max(0, totalDbCount - 1);
      updateTotalCountBadges(totalDbCount);
      safeCacheItems(allItems);
      applyFilters(false);
      computeActivityData();
      if (currentMainTab === 'activity') renderActivityView();
    }
  });

  // Listen for explicit activity logs (deletions, modifications, additions)
  try {
    firebaseDb.ref('vijaya_holding/activity_logs').on('child_added', (snapshot) => {
      const log = snapshot.val();
      if (log && typeof log === 'object') {
        const key = snapshot.key;
        if (!activityLogs.some(l => l._key === key)) {
          activityLogs.unshift({ ...log, _key: key });
          computeActivityData();
          if (currentMainTab === 'activity') renderActivityView();
        }
      }
    });
  } catch (logErr) {
    console.warn("Activity log listener notice:", logErr);
  }

  // Listen for dedicated Stock IN / OUT logs so quantity changes sync live
  try {
    firebaseDb.ref('vijaya_holding/stock_logs').on('child_added', (snapshot) => {
      const log = snapshot.val();
      if (log && typeof log === 'object') {
        const key = snapshot.key;
        if (!stockLogs.some(l => l._key === key)) {
          stockLogs.unshift({ ...log, _key: key });
          computeActivityData();
          if (currentMainTab === 'activity') renderActivityView();
        }
      }
    });
  } catch (sLogErr) {
    console.warn("Stock log listener notice:", sLogErr);
  }
}

async function loadInventoryData(showNotification = false) {
  updateConnectionStatus(false, "Connecting to Firebase...");
  showLoadingSkeleton();

  let activePath = 'vijaya_holding/items';
  window.currentDbPath = activePath;
  const pathEl = document.getElementById('dbPathDisplay');
  if (pathEl) pathEl.textContent = activePath;

  // 1. Fetch exact shallow count immediately in background
  fetchTotalDatabaseCount();

  // Fetch audit logs & stock movement logs in background
  if (firebaseDb) {
    try {
      const [logsSnap, stockLogsSnap] = await Promise.all([
        firebaseDb.ref('vijaya_holding/activity_logs').once('value'),
        firebaseDb.ref('vijaya_holding/stock_logs').once('value').catch(() => null),
      ]);
      const logsVal = logsSnap ? logsSnap.val() : null;
      if (logsVal && typeof logsVal === 'object') {
        activityLogs = Object.keys(logsVal).map(k => ({ ...logsVal[k], _key: k }));
      }
      const stockLogsVal = stockLogsSnap ? stockLogsSnap.val() : null;
      if (stockLogsVal && typeof stockLogsVal === 'object') {
        stockLogs = Object.keys(stockLogsVal).map(k => ({ ...stockLogsVal[k], _key: k }));
      }
    } catch (lErr) {
      console.warn("Activity/stock logs initial fetch notice:", lErr);
    }
  }

  let fetchedData = null;

  // 2. Fetch full catalog via Firebase Web SDK
  if (firebaseDb) {
    try {
      const snap = await firebaseDb.ref(activePath).once('value');
      fetchedData = snap.val();

      // Fallback check if vijaya_holding node was empty
      if (!fetchedData || typeof fetchedData !== 'object' || Object.keys(fetchedData).length === 0) {
        const altSnap = await firebaseDb.ref('wijaya_holding/items').once('value');
        const altData = altSnap.val();
        if (altData && typeof altData === 'object' && Object.keys(altData).length > 0) {
          activePath = 'wijaya_holding/items';
          window.currentDbPath = activePath;
          if (pathEl) pathEl.textContent = activePath;
          fetchedData = altData;
        }
      }
    } catch (sdkErr) {
      console.warn("Firebase SDK manual fetch failed, trying REST fallback:", sdkErr);
    }
  }

  // 3. Fallback to direct REST fetch if SDK failed
  if (!fetchedData || typeof fetchedData !== 'object') {
    fetchedData = await fallbackFetchAll();
  }

  // 4. Process and display the snapshot
  if (fetchedData && typeof fetchedData === 'object') {
    handleDatabaseSnapshot(fetchedData);
    setupRealtimeItemListeners();
    if (showNotification) {
      showToast(`Inventory updated: ${allItems.length} items loaded`, "success");
    }
  } else {
    hideLoadingSkeleton();
    showToast("No items found in database", "info");
    updateConnectionStatus(false, "No data");
  }
}

function initFirebaseListener() {
  // Setup connection state indicator
  if (firebaseDb) {
    firebaseDb.ref('.info/connected').on('value', (snap) => {
      rtdbConnected = snap.val() === true;
      if (rtdbConnected) {
        updateConnectionStatus(true, `Manual Sync Ready (${allItems.length} items)`);
      } else if (allItems.length > 0) {
        updateConnectionStatus(true, `Loaded (${allItems.length} items)`);
      } else {
        updateConnectionStatus(false, "Connecting...");
      }
    });
  }

  // Perform single initial manual load on page launch
  loadInventoryData(false);
}

function handleDatabaseSnapshot(data) {
  hideLoadingSkeleton();
  let list = [];
  if (Array.isArray(data)) {
    list = data.slice();
  } else if (data && typeof data === 'object') {
    Object.keys(data).forEach((k) => {
      const item = data[k];
      if (item && typeof item === 'object') {
        list.push({ ...item, _key: item._key || k });
      }
    });
  }

  // Sort newest first: updated_at || created_at || timestamp descending
  list.sort((a, b) => {
    const tA = Number(a.updated_at || a.created_at || a.timestamp || 0);
    const tB = Number(b.updated_at || b.created_at || b.timestamp || 0);
    return tB - tA;
  });

  allItems = list;
  totalDbCount = list.length;
  allItemsLoaded = true;

  safeCacheItems(allItems);
  populateCategoryDropdown();
  applyFilters(false);
  computeActivityData();
  if (currentMainTab === 'activity') {
    renderActivityView();
  }
  updateConnectionStatus(true, `Ready (${allItems.length} items)`);
}

async function fallbackFetchAll() {
  const paths = [
    '/vijaya_holding/items.json',
    '/wijaya_holding/items.json'
  ];

  for (const path of paths) {
    try {
      const res = await rtdbFetch(path);
      if (res.ok) {
        const data = await res.json();
        if (data && typeof data === 'object' && Object.keys(data).length > 0) {
          window.currentDbPath = path.includes('vijaya_holding') ? 'vijaya_holding/items' : 'wijaya_holding/items';
          const pathEl = document.getElementById('dbPathDisplay');
          if (pathEl) pathEl.textContent = window.currentDbPath;
          return data;
        }
      }
    } catch (e) {
      console.warn("Fallback REST fetch error:", e);
    }
  }
  return null;
}

async function refreshData() {
  const icon = document.getElementById('refreshIcon');
  if (icon) icon.classList.add('animate-spin');
  showToast("Refreshing inventory items...", "info");

  try {
    localStorage.removeItem('wijaya_cached_items');
    await loadInventoryData(true);
  } catch (e) {
    console.error("Refresh error:", e);
    showToast("Error refreshing items: " + e.message, "error");
  } finally {
    if (icon) icon.classList.remove('animate-spin');
  }
}

function updateConnectionStatus(isLive, label) {
  const badge = document.getElementById('connectionStatusBadge');
  const text = document.getElementById('connectionStatusText');
  if (text) text.textContent = label || '';

  if (badge) {
    badge.classList.remove('hidden');
    badge.title = label || (isLive ? "Live Synced" : "Disconnected");
    const dot = badge.querySelector('span:first-child');
    if (dot) {
      if (isLive) {
        dot.className = "w-2.5 h-2.5 rounded-full bg-emerald-500 ring-4 ring-emerald-100 animate-pulse";
      } else {
        dot.className = "w-2.5 h-2.5 rounded-full bg-amber-500 ring-4 ring-amber-100";
      }
    }
  }
}

function showLoadingSkeleton() {
  const el = document.getElementById('loadingState');
  if (el) el.classList.remove('hidden');
  const empty = document.getElementById('emptyState');
  if (empty) empty.classList.add('hidden');
}

function hideLoadingSkeleton() {
  const el = document.getElementById('loadingState');
  if (el) el.classList.add('hidden');
}

// --------------------------------------------------------------------------
// FILTERING, SEARCHING & SORTING
// --------------------------------------------------------------------------
function hasActiveFilters() {
  return (currentSearchQuery && currentSearchQuery.length > 0) ||
    (selectedCategory && selectedCategory !== 'ALL') ||
    (selectedStockFilter && selectedStockFilter !== 'ALL') ||
    (selectedSort && selectedSort !== 'NEWEST');
}

function handleSearch(val) {
  currentSearchQuery = (val || '').trim().toLowerCase();
  const clearBtn = document.getElementById('clearSearchBtn');
  if (currentSearchQuery.length > 0) {
    clearBtn.classList.remove('hidden');
  } else {
    clearBtn.classList.add('hidden');
  }
  applyFilters(true);
}

function clearSearch() {
  const input = document.getElementById('searchInput');
  if (input) input.value = '';
  currentSearchQuery = '';
  const clearBtn = document.getElementById('clearSearchBtn');
  if (clearBtn) clearBtn.classList.add('hidden');
  const catSelect = document.getElementById('categoryFilter');
  if (catSelect) catSelect.value = 'ALL';
  const stockSelect = document.getElementById('stockFilter');
  if (stockSelect) stockSelect.value = 'ALL';
  const sortSelect = document.getElementById('sortBy');
  if (sortSelect) sortSelect.value = 'NEWEST';
  selectedCategory = 'ALL';
  selectedStockFilter = 'ALL';
  selectedSort = 'NEWEST';

  currentPage = 1;
  applyFilters(true);
}

function handleFilterChange() {
  selectedCategory = document.getElementById('categoryFilter').value;
  selectedStockFilter = document.getElementById('stockFilter').value;
  selectedSort = document.getElementById('sortBy').value;
  applyFilters(true);
}

function populateCategoryDropdown() {
  const select = document.getElementById('categoryFilter');
  const datalist = document.getElementById('categoryDatalist');
  const currentVal = select.value;

  const categories = new Set();
  allItems.forEach((it) => {
    const cat = (it.category || '').trim();
    if (cat) categories.add(cat);
  });

  const sorted = Array.from(categories).sort();

  // Dropdown
  select.innerHTML = '<option value="ALL">All Categories</option>';
  sorted.forEach((c) => {
    const opt = document.createElement('option');
    opt.value = c;
    opt.textContent = c;
    select.appendChild(opt);
  });
  select.value = currentVal;

  // Datalist for edit modal
  if (datalist) {
    datalist.innerHTML = '';
    sorted.forEach((c) => {
      const opt = document.createElement('option');
      opt.value = c;
      datalist.appendChild(opt);
    });
  }
}

function applyFilters(resetPage = false) {
  isSearchMode = hasActiveFilters();
  let result = [...allItems];

  // 1. Search Query
  if (currentSearchQuery) {
    result = result.filter((it) => {
      const name = String(it.item_name || '').toLowerCase();
      const numericSku = String(it.numeric_sku || '').toLowerCase();
      const sku = String(it.sku || it.item_code || '').toLowerCase();
      const category = String(it.category || '').toLowerCase();
      const subCat = String(it.sub_category || '').toLowerCase();
      const model = String(it.model || '').toLowerCase();
      const options = String(it.options || it.item_options || it.option_1 || '').toLowerCase();
      const location = String(it.location || '').toLowerCase();
      const desc = String(it.description || '').toLowerCase();
      const price = String(it.price || it.itemRetailPrice || '').toLowerCase();

      return name.includes(currentSearchQuery) ||
        numericSku.includes(currentSearchQuery) ||
        sku.includes(currentSearchQuery) ||
        category.includes(currentSearchQuery) ||
        subCat.includes(currentSearchQuery) ||
        model.includes(currentSearchQuery) ||
        options.includes(currentSearchQuery) ||
        location.includes(currentSearchQuery) ||
        desc.includes(currentSearchQuery) ||
        price.includes(currentSearchQuery);
    });
  }

  // 2. Category Filter
  if (selectedCategory && selectedCategory !== 'ALL') {
    result = result.filter((it) => (it.category || '').trim() === selectedCategory);
  }

  // 3. Stock Status Filter
  if (selectedStockFilter === 'IN_STOCK') {
    result = result.filter((it) => getItemQtyNumber(it) > 5);
  } else if (selectedStockFilter === 'LOW_STOCK') {
    result = result.filter((it) => {
      const q = getItemQtyNumber(it);
      return q > 0 && q <= 5;
    });
  } else if (selectedStockFilter === 'OUT_OF_STOCK') {
    result = result.filter((it) => getItemQtyNumber(it) <= 0);
  }

  // 4. Sorting
  result.sort((a, b) => {
    if (selectedSort === 'NAME_ASC') {
      return String(a.item_name || '').localeCompare(String(b.item_name || ''));
    } else if (selectedSort === 'NAME_DESC') {
      return String(b.item_name || '').localeCompare(String(a.item_name || ''));
    } else if (selectedSort === 'QTY_DESC') {
      return getItemQtyNumber(b) - getItemQtyNumber(a);
    } else if (selectedSort === 'QTY_ASC') {
      return getItemQtyNumber(a) - getItemQtyNumber(b);
    } else if (selectedSort === 'PRICE_DESC') {
      return getItemPriceNumber(b) - getItemPriceNumber(a);
    } else if (selectedSort === 'PRICE_ASC') {
      return getItemPriceNumber(a) - getItemPriceNumber(b);
    } else {
      // NEWEST
      const tA = Number(a.updated_at || a.created_at || a.timestamp || 0);
      const tB = Number(b.updated_at || b.created_at || b.timestamp || 0);
      return tB - tA;
    }
  });

  filteredItems = result;
  if (resetPage) {
    currentPage = 1;
  } else {
    const totalPages = Math.max(1, Math.ceil(filteredItems.length / pageSize));
    if (currentPage > totalPages) {
      currentPage = totalPages;
    }
    if (currentPage < 1) {
      currentPage = 1;
    }
  }
  renderKPIs();
  renderItems();
  renderFilterPills();
  updateApprovalNotifications();
}

function renderFilterPills() {
  const container = document.getElementById('filterPillContainer');
  if (!container) return;
  container.innerHTML = '';

  if (currentSearchQuery) {
    container.appendChild(createPill(`Search: "${currentSearchQuery}"`, () => clearSearch()));
  }
  if (selectedCategory !== 'ALL') {
    container.appendChild(createPill(`Cat: ${selectedCategory}`, () => {
      document.getElementById('categoryFilter').value = 'ALL';
      handleFilterChange();
    }));
  }
  if (selectedStockFilter !== 'ALL') {
    container.appendChild(createPill(`Stock: ${selectedStockFilter.replace('_', ' ')}`, () => {
      document.getElementById('stockFilter').value = 'ALL';
      handleFilterChange();
    }));
  }
}

function createPill(text, onRemove) {
  const span = document.createElement('span');
  span.className = "inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] bg-slate-100 text-slate-700 border border-slate-200";
  span.innerHTML = `<span>${escapeHtml(text)}</span><button class="hover:text-red-500 font-bold">&times;</button>`;
  span.querySelector('button').onclick = onRemove;
  return span;
}

function getItemQtyNumber(it) {
  if (typeof it.itemQuantity === 'number') return it.itemQuantity;
  const parsed = parseFloat(it.quantity || 0);
  return isNaN(parsed) ? 0 : parsed;
}

function getItemPriceNumber(it) {
  if (typeof it.itemRetailPrice === 'number') return it.itemRetailPrice;
  const clean = String(it.price || '0').replace(/[^0-9.]/g, '');
  const parsed = parseFloat(clean);
  return isNaN(parsed) ? 0 : parsed;
}

// --------------------------------------------------------------------------
// --------------------------------------------------------------------------
// PHOTO URL / BASE64 FORMATTER & SEPARATE STORAGE HANDLER
// (Stores photos in dedicated 'item_photos/$key' node so main items list is lightweight)
// --------------------------------------------------------------------------
const firestoreImgCache = {};
async function resolveFirestoreImage(uri) {
  if (!uri || firestoreImgCache[uri]) return;
  if (!uri.startsWith('rtdb://') && !uri.startsWith('firestore://')) return;

  try {
    const cleanKey = uri.replace(/^(rtdb|firestore):\/\/item_photos\//, '').split('/')[0];
    let b64 = null;

    // 1. Try reading from RTDB item_photos node via SDK
    if (firebaseDb) {
      try {
        const snap = await firebaseDb.ref(`item_photos/${cleanKey}`).get();
        if (snap.exists()) {
          const data = snap.val();
          b64 = data && data.image_base64;
        }
      } catch (e) {
        console.warn("RTDB photo read notice:", e);
      }
    }

    // 2. Fallback to RTDB REST API
    if (!b64) {
      try {
        const res = await rtdbFetch(`/item_photos/${cleanKey}.json`);
        if (res.ok) {
          const data = await res.json();
          b64 = data && data.image_base64;
        }
      } catch (e) {}
    }

    if (b64) {
      const src = 'data:image/jpeg;base64,' + b64.replace(/^data:image\/[a-zA-Z0-9]+;base64,/, '');
      firestoreImgCache[uri] = src;
      firestoreImgCache[`rtdb://item_photos/${cleanKey}`] = src;
      firestoreImgCache[`firestore://item_photos/${cleanKey}`] = src;

      document.querySelectorAll(`img[data-photo-url="${uri}"]`).forEach((el) => {
        el.src = src;
        el.classList.remove('hidden');
        if (el.nextElementSibling && el.nextElementSibling.classList.contains('placeholder-avatar')) {
          el.nextElementSibling.classList.add('hidden');
        }
      });
      // Also update detail drawer if active
      const drawerImg = document.getElementById('drawerImage');
      if (drawerImg && (drawerImg.getAttribute('data-photo-url') === uri || drawerImg.getAttribute('data-photo-url') === `rtdb://item_photos/${cleanKey}` || drawerImg.getAttribute('data-photo-url') === `firestore://item_photos/${cleanKey}`)) {
        drawerImg.src = src;
        drawerImg.classList.remove('hidden');
        const dPlace = document.getElementById('drawerImagePlaceholder');
        if (dPlace) dPlace.classList.add('hidden');
      }
      // Also update lightbox if active
      const lbImg = document.getElementById('lightboxImage');
      if (lbImg && (lbImg.getAttribute('data-photo-url') === uri || lbImg.getAttribute('data-photo-url') === `rtdb://item_photos/${cleanKey}` || lbImg.getAttribute('data-photo-url') === `firestore://item_photos/${cleanKey}`)) {
        lbImg.src = src;
      }
    }
  } catch (e) {
    console.warn('Image fetch error:', e);
  }
}

async function saveImageToFirestore(base64Data, itemKey) {
  if (!base64Data || typeof base64Data !== 'string') return null;
  const cleanKey = (itemKey || 'item_' + Date.now()).replace(/[^a-zA-Z0-9_-]/g, '_');
  const rtdbUri = `rtdb://item_photos/${cleanKey}`;
  const cleanB64 = base64Data.replace(/^data:image\/[a-zA-Z0-9]+;base64,/, '');

  // Pre-cache immediately for local zero-latency UI
  const displayDataUri = 'data:image/jpeg;base64,' + cleanB64;
  firestoreImgCache[rtdbUri] = displayDataUri;
  firestoreImgCache[`firestore://item_photos/${cleanKey}`] = displayDataUri;

  const payload = {
    item_key: cleanKey,
    image_base64: cleanB64,
    size_bytes: cleanB64.length,
    content_type: 'image/jpeg',
    updated_at: Date.now()
  };

  // 1. Save to dedicated separate RTDB node: item_photos/$cleanKey via SDK
  if (firebaseDb) {
    try {
      await firebaseDb.ref(`item_photos/${cleanKey}`).set(payload);
      return rtdbUri;
    } catch (dbErr) {
      console.warn("RTDB SDK set notice, trying REST fallback:", dbErr);
    }
  }

  // 2. REST API fallback to RTDB item_photos
  try {
    const res = await rtdbFetch(`/item_photos/${cleanKey}.json`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload)
    });
    if (res.ok) return rtdbUri;
  } catch (restErr) {
    console.warn("RTDB REST write notice:", restErr);
  }

  return rtdbUri;
}

function formatPhotoSrc(photo) {
  if (!photo || typeof photo !== 'string') return '';
  photo = photo.trim();
  if (!photo) return '';

  // Cloud reference (rtdb:// or firestore://)
  if (photo.startsWith('rtdb://') || photo.startsWith('firestore://')) {
    if (firestoreImgCache[photo]) return firestoreImgCache[photo];
    resolveFirestoreImage(photo);
    return '';
  }

  // Already formatted Data URI or Web URL
  if (photo.startsWith('data:image/') || photo.startsWith('http://') || photo.startsWith('https://')) {
    return photo;
  }

  // Ignore local phone filesystem paths (e.g. /data/user/0/... or /storage/emulated/...)
  if (
    photo.startsWith('/data/') ||
    photo.startsWith('/storage/') ||
    photo.startsWith('/var/') ||
    photo.startsWith('content://') ||
    photo.startsWith('file://') ||
    (photo.length < 300 && (photo.endsWith('.jpg') || photo.endsWith('.png') || photo.endsWith('.jpeg')))
  ) {
    return '';
  }

  // Base64 JPEG starts with /9j/
  if (photo.startsWith('/9j/')) {
    return 'data:image/jpeg;base64,' + photo;
  }

  // Base64 PNG starts with iVBORw0KGgo
  if (photo.startsWith('iVBORw0KGgo')) {
    return 'data:image/png;base64,' + photo;
  }

  // Base64 WebP starts with UklGR
  if (photo.startsWith('UklGR')) {
    return 'data:image/webp;base64,' + photo;
  }

  // If it looks like base64 content
  if (photo.length > 50) {
    return 'data:image/jpeg;base64,' + photo;
  }

  return photo;
}

// --------------------------------------------------------------------------
// STATS / KPIS
// --------------------------------------------------------------------------
function parseNumericPriceValue(raw) {
  if (typeof raw === 'number') return Number.isFinite(raw) ? raw : 0;
  if (raw === null || raw === undefined) return 0;
  const noCommas = String(raw).replace(/,/g, '');
  const match = noCommas.match(/\d+(?:\.\d+)?/);
  if (!match) return 0;
  const parsed = parseFloat(match[0]);
  return Number.isFinite(parsed) ? parsed : 0;
}

function itemHasPriceAdded(it) {
  if (!it || typeof it !== 'object') return false;
  return (
    parseNumericPriceValue(it.itemRetailPrice) > 0 ||
    parseNumericPriceValue(it.price) > 0 ||
    parseNumericPriceValue(it.item_price) > 0 ||
    parseNumericPriceValue(it.work_in_price) > 0 ||
    parseNumericPriceValue(it.priority_price) > 0 ||
    parseNumericPriceValue(it.technician_price) > 0
  );
}

function renderKPIs() {
  let totalQty = 0;
  let totalValue = 0;
  let lowStockCount = 0;
  let pricedCount = 0;

  allItems.forEach((it) => {
    const qty = getItemQtyNumber(it);
    const price = getItemPriceNumber(it);
    totalQty += qty;
    totalValue += (qty * price);
    if (qty <= 5) {
      lowStockCount++;
    }
    if (itemHasPriceAdded(it)) {
      pricedCount++;
    }
  });

  const totalCount = Math.max(totalDbCount, allItems.length);
  const completenessPct = allItems.length > 0 ? (pricedCount / allItems.length) * 100 : 0;
  const completenessText = `${completenessPct.toFixed(2)}%`;

  document.getElementById('statTotalItems').textContent = totalCount.toLocaleString();
  document.getElementById('statTotalQty').textContent = totalQty.toLocaleString();
  document.getElementById('statTotalValuation').textContent = "Rs. " + totalValue.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  document.getElementById('statLowStock').textContent = lowStockCount.toLocaleString();

  document.getElementById('filteredCount').textContent = filteredItems.length.toLocaleString();
  const totalItemsEl = document.getElementById('totalItemsCount');
  if (totalItemsEl) totalItemsEl.textContent = totalCount.toLocaleString();

  const completenessEl = document.getElementById('stockCompletenessPct');
  if (completenessEl) completenessEl.textContent = completenessText;
  const completenessWrapper = document.getElementById('stockCompletenessWrapper');
  if (completenessWrapper) {
    completenessWrapper.title = `${pricedCount.toLocaleString()} of ${allItems.length.toLocaleString()} items have a price added`;
  }

  const pagDb = document.getElementById('paginationDbTotalText');
  if (pagDb) pagDb.textContent = totalCount.toLocaleString();
  const badge = document.getElementById('catalogCountBadge');
  if (badge && totalCount > 0) {
    badge.textContent = `${totalCount.toLocaleString()} in DB`;
    badge.classList.remove('hidden');
  }
}

// --------------------------------------------------------------------------
// VIEW SWITCH (Table vs Grid)
// --------------------------------------------------------------------------
function switchViewMode(mode) {
  currentViewMode = mode;
  try {
    localStorage.setItem('wijaya_dashboard_view_mode', mode);
  } catch (e) {}
  const tableBtn = document.getElementById('viewTableBtn');
  const gridBtn = document.getElementById('viewGridBtn');
  const tableView = document.getElementById('tableView');
  const gridView = document.getElementById('gridView');

  if (mode === 'table') {
    tableView.classList.remove('hidden');
    gridView.classList.add('hidden');
    tableBtn.className = "px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors bg-white text-blue-600 shadow-2xs";
    gridBtn.className = "px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors text-slate-500 hover:text-slate-800";
  } else {
    tableView.classList.add('hidden');
    gridView.classList.remove('hidden');
    gridBtn.className = "px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors bg-white text-blue-600 shadow-2xs";
    tableBtn.className = "px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors text-slate-500 hover:text-slate-800";
  }
  renderItems();
}

// --------------------------------------------------------------------------
// PAGINATION LOGIC & HELPERS
// --------------------------------------------------------------------------
function getTotalPages() {
  return Math.max(1, Math.ceil(filteredItems.length / pageSize));
}

function getCurrentPageItems() {
  const total = filteredItems.length;
  const totalPages = getTotalPages();
  if (currentPage > totalPages) currentPage = totalPages;
  if (currentPage < 1) currentPage = 1;

  const startIdx = (currentPage - 1) * pageSize;
  const endIdx = Math.min(startIdx + pageSize, total);
  return {
    items: filteredItems.slice(startIdx, endIdx),
    start: total === 0 ? 0 : startIdx + 1,
    end: endIdx,
    total: total,
    totalPages: totalPages
  };
}

async function goToPage(page) {
  const totalPages = getTotalPages();
  const targetPage = Math.max(1, Math.min(page, totalPages));
  if (targetPage === currentPage && filteredItems.length > 0) return;
  currentPage = targetPage;
  renderItems();

  const anchor = document.getElementById('inventoryHeader') || document.getElementById('tableView') || document.getElementById('gridView');
  if (anchor) {
    anchor.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }
}

function handlePageSizeChange(newSize) {
  pageSize = parseInt(newSize, 10) || 25;
  try {
    localStorage.setItem('wijaya_dashboard_page_size', String(pageSize));
  } catch (_) {}
  currentPage = 1;
  renderItems();
}

function handleJumpToPage() {
  const input = document.getElementById('jumpToPageInput');
  if (!input) return;
  const val = parseInt(input.value, 10);
  if (isNaN(val)) return;
  goToPage(val);
}

function renderPagination(start, end, total, totalPages) {
  const card = document.getElementById('paginationCard');
  if (!card) return;

  if (total === 0) {
    card.classList.add('hidden');
    const topBadge = document.getElementById('pageRangeTopBadge');
    if (topBadge) topBadge.textContent = '0–0';
    return;
  }
  card.classList.remove('hidden');

  const rangeEl = document.getElementById('paginationRangeText');
  const totalEl = document.getElementById('paginationTotalText');
  const topRangeEl = document.getElementById('pageRangeTopBadge');
  const curPageIndicator = document.getElementById('currentPageIndicator');
  const totalPagesIndicator = document.getElementById('totalPagesIndicator');
  const jumpInput = document.getElementById('jumpToPageInput');
  const pillsContainer = document.getElementById('pagePillsContainer');
  const firstBtn = document.getElementById('firstPageBtn');
  const prevBtn = document.getElementById('prevPageBtn');
  const nextBtn = document.getElementById('nextPageBtn');
  const lastBtn = document.getElementById('lastPageBtn');
  const psSelect = document.getElementById('pageSizeSelect');

  if (psSelect && String(psSelect.value) !== String(pageSize)) {
    psSelect.value = String(pageSize);
  }

  const rangeText = `${start}–${end}`;
  if (rangeEl) rangeEl.textContent = rangeText;
  if (totalEl) totalEl.textContent = total.toLocaleString();
  if (topRangeEl) topRangeEl.textContent = rangeText;
  if (curPageIndicator) curPageIndicator.textContent = currentPage;
  if (totalPagesIndicator) totalPagesIndicator.textContent = totalPages;
  if (jumpInput) {
    jumpInput.value = currentPage;
    jumpInput.max = totalPages;
  }

  const isFirst = currentPage <= 1;
  if (firstBtn) firstBtn.disabled = isFirst;
  if (prevBtn) prevBtn.disabled = isFirst;

  const isLast = currentPage >= totalPages;
  if (nextBtn) nextBtn.disabled = isLast;
  if (lastBtn) lastBtn.disabled = isLast;

  if (pillsContainer) {
    pillsContainer.innerHTML = '';
    const isMobileScreen = window.innerWidth < 640;

    if (isMobileScreen) {
      const startP = Math.max(1, currentPage - 1);
      const endP = Math.min(totalPages, currentPage + 1);
      if (startP > 1) {
        pillsContainer.appendChild(createPageButton(1, 1 === currentPage));
        if (startP > 2) pillsContainer.appendChild(createEllipsis());
      }
      for (let p = startP; p <= endP; p++) {
        pillsContainer.appendChild(createPageButton(p, p === currentPage));
      }
      if (endP < totalPages) {
        if (endP < totalPages - 1) pillsContainer.appendChild(createEllipsis());
        pillsContainer.appendChild(createPageButton(totalPages, totalPages === currentPage));
      }
    } else if (totalPages <= 7) {
      for (let p = 1; p <= totalPages; p++) {
        pillsContainer.appendChild(createPageButton(p, p === currentPage));
      }
    } else {
      // Always show page 1
      pillsContainer.appendChild(createPageButton(1, 1 === currentPage));

      let startPage = Math.max(2, currentPage - 1);
      let endPage = Math.min(totalPages - 1, currentPage + 1);

      if (currentPage <= 3) {
        startPage = 2;
        endPage = 4;
      } else if (currentPage >= totalPages - 2) {
        startPage = totalPages - 3;
        endPage = totalPages - 1;
      }

      if (startPage > 2) {
        pillsContainer.appendChild(createEllipsis());
      }

      for (let p = startPage; p <= endPage; p++) {
        pillsContainer.appendChild(createPageButton(p, p === currentPage));
      }

      if (endPage < totalPages - 1) {
        pillsContainer.appendChild(createEllipsis());
      }

      // Always show last page
      pillsContainer.appendChild(createPageButton(totalPages, totalPages === currentPage));
    }
  }
}

function createPageButton(pageNumber, isActive) {
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.textContent = pageNumber;
  if (isActive) {
    btn.className = "w-8 h-8 rounded-lg bg-blue-600 text-white font-bold text-xs shadow-2xs flex items-center justify-center cursor-default";
    btn.setAttribute('aria-current', 'page');
  } else {
    btn.className = "w-8 h-8 rounded-lg border border-transparent hover:border-slate-200 text-slate-700 hover:bg-slate-100 font-semibold text-xs flex items-center justify-center transition-colors cursor-pointer";
    btn.onclick = () => goToPage(pageNumber);
  }
  return btn;
}

function createEllipsis() {
  const span = document.createElement('span');
  span.className = "w-6 h-8 flex items-center justify-center text-slate-400 text-xs font-semibold select-none";
  span.textContent = "…";
  return span;
}

// --------------------------------------------------------------------------
// RENDER ITEMS (Table & Grid)
// --------------------------------------------------------------------------
function renderItems() {
  const emptyState = document.getElementById('emptyState');
  const tableBody = document.getElementById('tableBody');
  const gridView = document.getElementById('gridView');
  const paginationCard = document.getElementById('paginationCard');

  if (filteredItems.length === 0) {
    emptyState.classList.remove('hidden');
    tableBody.innerHTML = '';
    gridView.innerHTML = '';
    if (paginationCard) paginationCard.classList.add('hidden');
    renderPagination(0, 0, 0, 1);
    return;
  }
  emptyState.classList.add('hidden');

  const pageInfo = getCurrentPageItems();

  if (currentViewMode === 'table') {
    renderTableView(pageInfo.items);
  } else {
    renderGridView(pageInfo.items);
  }

  renderPagination(pageInfo.start, pageInfo.end, pageInfo.total, pageInfo.totalPages);
  updateBulkCategoryUI();
  lucide.createIcons();
}

function renderTableView(items) {
  const tableBody = document.getElementById('tableBody');
  tableBody.innerHTML = '';
  const list = items || getCurrentPageItems().items;

  list.forEach((it) => {
    const key = it._key || '';
    const isSelected = isBulkCategoryMode && selectedItemKeys.has(key);

    const tr = document.createElement('tr');
    tr.className = isSelected
      ? "bg-indigo-50/70 hover:bg-indigo-100/70 transition-colors group cursor-pointer"
      : "hover:bg-slate-50/80 transition-colors group cursor-pointer";
    tr.onclick = (e) => {
      if (e.target.closest('button') || e.target.closest('input[type="checkbox"]')) {
        return;
      }
      if (isBulkCategoryMode) {
        toggleBulkItemSelection(key, !selectedItemKeys.has(key));
        return;
      }
      openDetailDrawer(it);
    };

    const name = it.item_name || 'Unnamed Item';
    const sku = it.numeric_sku || it.sku || it.item_code || '-';
    const model = it.model || '';
    const category = it.category || '-';
    const subCat = it.sub_category || '';
    const qtyNum = getItemQtyNumber(it);
    const uom = it.uom || '';
    const price = it.price || it.itemRetailPrice || '0';
    const photo = it.photo_url || '';
    const location = it.location || '';
    const options = it.options || it.item_options || it.option_1 || '';

    // Badge class
    let badgeHtml = '';
    if (qtyNum > 5) {
      badgeHtml = `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold badge-in-stock">
        <span class="w-1.5 h-1.5 rounded-full bg-emerald-500"></span>${qtyNum} ${escapeHtml(uom)}
      </span>`;
    } else if (qtyNum > 0) {
      badgeHtml = `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold badge-low-stock">
        <span class="w-1.5 h-1.5 rounded-full bg-amber-500"></span>Low: ${qtyNum} ${escapeHtml(uom)}
      </span>`;
    } else {
      badgeHtml = `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold badge-out-of-stock">
        <span class="w-1.5 h-1.5 rounded-full bg-red-500"></span>Out of Stock
      </span>`;
    }

    // Image thumbnail
    const photoSrc = formatPhotoSrc(photo);
    let imageHtml = '';
    if (photoSrc || (photo && (photo.startsWith('rtdb://') || photo.startsWith('firestore://')))) {
      imageHtml = `
        <div class="w-10 h-10 rounded-lg overflow-hidden bg-slate-100 border border-slate-200 shrink-0 cursor-zoom-in relative flex items-center justify-center" onclick="event.stopPropagation(); if(!isBulkCategoryMode) openLightbox('${escapeHtml(key)}'); else toggleBulkItemSelection('${escapeHtml(key)}', !selectedItemKeys.has('${escapeHtml(key)}'));">
          <img src="${escapeHtml(photoSrc)}" data-photo-url="${escapeHtml(photo)}" alt="Thumbnail" class="w-full h-full object-cover ${photoSrc ? '' : 'hidden'}" onerror="this.style.display='none'; if(this.nextElementSibling) this.nextElementSibling.classList.remove('hidden');" />
          <div class="${photoSrc ? 'hidden' : ''} placeholder-avatar w-full h-full flex items-center justify-center text-slate-300 absolute inset-0"><i data-lucide="package" class="w-4 h-4"></i></div>
        </div>`;
    } else {
      imageHtml = `
        <div class="w-10 h-10 rounded-lg bg-slate-100 border border-slate-200 flex items-center justify-center text-slate-300 shrink-0">
          <i data-lucide="package" class="w-4 h-4"></i>
        </div>`;
    }

    // Pricing column
    const otherPrices = [];
    if (it.work_in_price) otherPrices.push(`Work-in: ${escapeHtml(String(it.work_in_price))}`);
    if (it.priority_price) otherPrices.push(`Priority: ${escapeHtml(String(it.priority_price))}`);
    if (it.technician_price) otherPrices.push(`Tech: ${escapeHtml(String(it.technician_price))}`);

    const inlineCheckboxHtml = isBulkCategoryMode
      ? `<input
          type="checkbox"
          data-bulk-key="${escapeHtml(key)}"
          ${isSelected ? 'checked' : ''}
          onclick="event.stopPropagation();"
          onchange="toggleBulkItemSelection('${escapeHtml(key)}', this.checked)"
          class="w-4 h-4 rounded border-slate-300 text-indigo-600 focus:ring-indigo-500 cursor-pointer accent-indigo-600 shrink-0"
        />`
      : '';

    const isPendingApproval = isItemApprovalPending(it);
    const approvalComment = String(it.admin_approval_comment || '').trim();
    const approvalIconHtml = isPendingApproval
      ? `<span class="inline-flex items-center justify-center w-5 h-5 rounded-full bg-amber-100 text-amber-800 border border-amber-400 shrink-0" title="${escapeHtml(approvalComment ? `Admin Approval Pending: ${approvalComment}` : 'Admin Approval Pending')}">
          <i data-lucide="clock" class="w-3 h-3"></i>
        </span>`
      : '';

    tr.innerHTML = `
      <td class="py-3 px-3 sm:px-4">
        <div class="flex items-center gap-2.5">${inlineCheckboxHtml}${imageHtml}</div>
      </td>
      <td class="py-3 px-3 sm:px-4 font-mono font-medium text-slate-800 text-[11px] sm:text-xs whitespace-nowrap">${escapeHtml(sku)}</td>
      <td class="py-3 px-3 sm:px-4 min-w-[130px]">
        <div class="flex items-center gap-1.5">
          ${approvalIconHtml}
          <span class="font-semibold text-slate-900 leading-tight">${escapeHtml(name)}</span>
        </div>
        <div class="flex items-center gap-1.5 flex-wrap mt-0.5">
          ${model ? `<span class="text-[11px] text-slate-400">Model: ${escapeHtml(model)}</span>` : ''}
          <span class="sm:hidden inline-flex items-center px-1.5 py-0.2 rounded text-[10px] bg-slate-100 text-slate-700 font-medium">
            ${escapeHtml(category)}
          </span>
        </div>
      </td>
      <td class="py-3 px-3 sm:px-4 hidden sm:table-cell">
        <span class="inline-flex items-center px-2 py-0.5 rounded-md text-[11px] bg-slate-100 text-slate-700 font-medium">
          ${escapeHtml(category)}
        </span>
        ${subCat ? `<div class="text-[10px] text-slate-400 mt-0.5">${escapeHtml(subCat)}</div>` : ''}
      </td>
      <td class="py-3 px-3 sm:px-4 whitespace-nowrap">${badgeHtml}</td>
      <td class="py-3 px-3 sm:px-4 font-semibold text-slate-900 whitespace-nowrap text-xs cursor-pointer group/cell" onclick="event.stopPropagation(); if(!isBulkCategoryMode) openQuickPriceModal('${escapeHtml(key)}'); else toggleBulkItemSelection('${escapeHtml(key)}', !selectedItemKeys.has('${escapeHtml(key)}'));" title="Click pencil to edit prices">
        <div class="inline-flex items-center gap-1.5 px-2 py-1 -mx-2 rounded-lg hover:bg-slate-100/80 transition-colors">
          <span class="text-slate-900 group-hover/cell:text-blue-600 font-bold">Rs. ${escapeHtml(String(price))}</span>
          <i data-lucide="pencil" class="w-3.5 h-3.5 text-slate-400 group-hover/cell:text-blue-600 transition-colors"></i>
        </div>
      </td>
      <td class="py-3 px-3 sm:px-4 hidden xl:table-cell text-[11px] text-slate-500 whitespace-nowrap cursor-pointer hover:bg-slate-50/70 transition-colors" onclick="event.stopPropagation(); if(!isBulkCategoryMode) openQuickPriceModal('${escapeHtml(key)}'); else toggleBulkItemSelection('${escapeHtml(key)}', !selectedItemKeys.has('${escapeHtml(key)}'));" title="Click to edit other rates">
        ${otherPrices.length > 0 ? otherPrices.join('<br>') : '<span class="text-slate-300 hover:text-blue-600 flex items-center gap-1 transition-colors"><i data-lucide="pencil" class="w-3 h-3"></i> Add rates</span>'}
      </td>
      <td class="py-3 px-3 sm:px-4 hidden lg:table-cell text-[11px] text-slate-500">
        ${location ? `<div class="flex items-center gap-1 text-slate-600"><i data-lucide="map-pin" class="w-3 h-3 text-slate-400"></i> ${escapeHtml(location)}</div>` : ''}
        ${options ? `<div class="text-slate-400 truncate max-w-xs">${escapeHtml(options)}</div>` : ''}
      </td>
      <td class="py-3 px-3 sm:px-4 text-right whitespace-nowrap">
        <button
          type="button"
          onclick="event.stopPropagation(); openEditModal('${escapeHtml(key)}')"
          class="inline-flex items-center gap-1.5 px-2.5 py-1.5 sm:px-3 bg-blue-50 hover:bg-blue-600 text-blue-700 hover:text-white rounded-xl text-xs font-semibold transition-all shadow-2xs border border-blue-200 hover:border-transparent cursor-pointer"
        >
          <i data-lucide="edit-3" class="w-3.5 h-3.5"></i>
          <span class="hidden xs:inline sm:inline">Edit</span>
        </button>
      </td>
    `;

    tableBody.appendChild(tr);
  });
}

function renderGridView(items) {
  const gridView = document.getElementById('gridView');
  gridView.innerHTML = '';
  const list = items || getCurrentPageItems().items;

  list.forEach((it) => {
    const key = it._key || '';
    const isSelected = isBulkCategoryMode && selectedItemKeys.has(key);

    const card = document.createElement('div');
    card.className = isSelected
      ? "bg-indigo-50/40 border-2 border-indigo-500 rounded-2xl p-4 shadow-sm hover:shadow-md transition-all flex flex-col justify-between group cursor-pointer"
      : "bg-white border border-slate-200/80 rounded-2xl p-4 shadow-xs hover:shadow-md transition-all flex flex-col justify-between group";

    if (isBulkCategoryMode) {
      card.onclick = (e) => {
        if (e.target.closest('button') || e.target.closest('input[type="checkbox"]')) return;
        toggleBulkItemSelection(key, !selectedItemKeys.has(key));
      };
    }

    const name = it.item_name || 'Unnamed Item';
    const sku = it.numeric_sku || it.sku || it.item_code || '-';
    const model = it.model || '';
    const category = it.category || 'General';
    const qtyNum = getItemQtyNumber(it);
    const uom = it.uom || '';
    const price = it.price || it.itemRetailPrice || '0';
    const photo = it.photo_url || '';
    const photoSrc = formatPhotoSrc(photo);
    const location = it.location || '';

    // Status badge
    let badgeHtml = '';
    if (qtyNum > 5) {
      badgeHtml = `<span class="px-2 py-0.5 rounded-full text-[10px] font-bold badge-in-stock">${qtyNum} ${escapeHtml(uom)}</span>`;
    } else if (qtyNum > 0) {
      badgeHtml = `<span class="px-2 py-0.5 rounded-full text-[10px] font-bold badge-low-stock">Low: ${qtyNum} ${escapeHtml(uom)}</span>`;
    } else {
      badgeHtml = `<span class="px-2 py-0.5 rounded-full text-[10px] font-bold badge-out-of-stock">Out of Stock</span>`;
    }

    const gridCheckboxHtml = isBulkCategoryMode
      ? `<label class="absolute top-2 left-2 z-10 inline-flex items-center justify-center w-7 h-7 rounded-lg bg-white/95 border ${isSelected ? 'border-indigo-500 shadow-sm' : 'border-slate-300'} cursor-pointer" onclick="event.stopPropagation();">
          <input
            type="checkbox"
            data-bulk-key="${escapeHtml(key)}"
            ${isSelected ? 'checked' : ''}
            onchange="toggleBulkItemSelection('${escapeHtml(key)}', this.checked)"
            class="w-4 h-4 rounded border-slate-300 text-indigo-600 focus:ring-indigo-500 cursor-pointer accent-indigo-600"
          />
        </label>`
      : '';

    const isPendingApproval = isItemApprovalPending(it);
    const approvalComment = String(it.admin_approval_comment || '').trim();
    const gridApprovalIconHtml = isPendingApproval
      ? `<span class="inline-flex items-center justify-center w-5 h-5 rounded-full bg-amber-100 text-amber-800 border border-amber-400 shrink-0" title="${escapeHtml(approvalComment ? `Admin Approval Pending: ${approvalComment}` : 'Admin Approval Pending')}">
          <i data-lucide="clock" class="w-3 h-3"></i>
        </span>`
      : '';

    card.innerHTML = `
      <div>
        <!-- Image Area -->
        <div class="relative w-full h-36 rounded-xl bg-slate-100 border border-slate-200 overflow-hidden mb-3 flex items-center justify-center cursor-pointer" onclick="if(!isBulkCategoryMode) openDetailDrawer('${escapeHtml(key)}')">
          ${gridCheckboxHtml}
          ${photoSrc || (photo && (photo.startsWith('rtdb://') || photo.startsWith('firestore://'))) ? `<img src="${escapeHtml(photoSrc)}" data-photo-url="${escapeHtml(photo)}" alt="Product" class="w-full h-full object-cover group-hover:scale-105 transition-transform duration-300 ${photoSrc ? '' : 'hidden'}" onerror="this.style.display='none';" /><div class="${photoSrc ? 'hidden' : ''} placeholder-avatar text-slate-300"><i data-lucide="package" class="w-10 h-10"></i></div>` : `<div class="text-slate-300"><i data-lucide="package" class="w-10 h-10"></i></div>`}
          <div class="absolute top-2 right-2">${badgeHtml}</div>
          <div class="absolute bottom-2 left-2 px-2 py-0.5 rounded bg-white/90 backdrop-blur-xs font-mono text-[10px] font-semibold text-slate-700 shadow-2xs">${escapeHtml(sku)}</div>
        </div>

        <!-- Titles -->
        <div class="cursor-pointer" onclick="if(!isBulkCategoryMode) openDetailDrawer('${escapeHtml(key)}')">
          <span class="text-[10px] font-bold uppercase tracking-wider text-blue-600">${escapeHtml(category)}</span>
          <div class="flex items-center gap-1.5 mt-0.5">
            ${gridApprovalIconHtml}
            <h3 class="text-sm font-bold text-slate-900 group-hover:text-blue-600 transition-colors line-clamp-1 leading-snug">${escapeHtml(name)}</h3>
          </div>
          ${model ? `<p class="text-[11px] text-slate-400 mt-0.5">Model: ${escapeHtml(model)}</p>` : ''}
          ${location ? `<p class="text-[11px] text-slate-500 mt-1 flex items-center gap-1"><i data-lucide="map-pin" class="w-3 h-3 text-slate-400"></i> ${escapeHtml(location)}</p>` : ''}
        </div>
      </div>

      <!-- Bottom Price & Edit Button -->
      <div class="mt-4 pt-3 border-t border-slate-100 flex items-center justify-between">
        <div class="cursor-pointer group/price flex items-center gap-2 hover:opacity-90 transition-opacity" onclick="event.stopPropagation(); if(!isBulkCategoryMode) openQuickPriceModal('${escapeHtml(key)}'); else toggleBulkItemSelection('${escapeHtml(key)}', !selectedItemKeys.has('${escapeHtml(key)}'));" title="Click pencil to edit prices">
          <div>
            <span class="text-[10px] text-slate-400 block leading-none">Retail Price</span>
            <span class="text-sm font-extrabold text-slate-900 group-hover/price:text-blue-600 transition-colors">Rs. ${escapeHtml(String(price))}</span>
          </div>
          <span class="p-1 rounded-md text-slate-400 group-hover/price:text-blue-600 group-hover/price:bg-blue-50 transition-colors">
            <i data-lucide="pencil" class="w-3.5 h-3.5"></i>
          </span>
        </div>

        <button
          type="button"
          onclick="event.stopPropagation(); openEditModal('${escapeHtml(key)}')"
          class="inline-flex items-center gap-1.5 px-3 py-1.5 bg-blue-50 hover:bg-blue-600 text-blue-700 hover:text-white rounded-xl text-xs font-semibold transition-all shadow-2xs border border-blue-200 hover:border-transparent cursor-pointer"
        >
          <i data-lucide="edit-3" class="w-3.5 h-3.5"></i>
          <span>Edit</span>
        </button>
      </div>
    `;

    gridView.appendChild(card);
  });
}

// --------------------------------------------------------------------------
// BULK ADD CATEGORY (MULTI-SELECT TAGGING)
// --------------------------------------------------------------------------
function toggleBulkCategoryMode(forceState) {
  const nextState = typeof forceState === 'boolean' ? forceState : !isBulkCategoryMode;
  isBulkCategoryMode = nextState;

  if (!isBulkCategoryMode) {
    selectedItemKeys.clear();
    const catInput = document.getElementById('bulkCategoryInput');
    const subInput = document.getElementById('bulkSubCategoryInput');
    if (catInput) catInput.value = '';
    if (subInput) subInput.value = '';
  }

  const bar = document.getElementById('bulkCategoryBar');
  const toggleBtn = document.getElementById('bulkCategoryToggleBtn');
  if (bar) {
    bar.classList.toggle('hidden', !isBulkCategoryMode);
  }
  if (toggleBtn) {
    if (isBulkCategoryMode) {
      toggleBtn.className = "inline-flex items-center justify-center gap-1.5 px-3.5 py-2 bg-indigo-600 hover:bg-indigo-700 text-white border border-indigo-600 rounded-xl text-xs font-semibold shadow-sm transition-all cursor-pointer active:scale-95 shrink-0";
    } else {
      toggleBtn.className = "inline-flex items-center justify-center gap-1.5 px-3.5 py-2 bg-indigo-50 hover:bg-indigo-100 text-indigo-700 border border-indigo-200 rounded-xl text-xs font-semibold transition-all cursor-pointer active:scale-95 shrink-0";
    }
  }

  renderItems();
}

function toggleBulkItemSelection(key, checked) {
  if (!key) return;
  if (checked) {
    selectedItemKeys.add(key);
  } else {
    selectedItemKeys.delete(key);
  }
  renderItems();
}

function toggleSelectAllOnPage(checked) {
  const pageItems = getCurrentPageItems().items || [];
  pageItems.forEach((it) => {
    const key = it._key || '';
    if (!key) return;
    if (checked) {
      selectedItemKeys.add(key);
    } else {
      selectedItemKeys.delete(key);
    }
  });
  renderItems();
}

function selectAllFilteredItems() {
  (filteredItems || []).forEach((it) => {
    if (it._key) selectedItemKeys.add(it._key);
  });
  renderItems();
  showToast(`Selected all ${selectedItemKeys.size} matching items`, 'info');
}

function clearBulkSelection() {
  selectedItemKeys.clear();
  renderItems();
}

function updateBulkCategoryUI() {
  const countEl = document.getElementById('bulkSelectedCount');
  const applyBtn = document.getElementById('bulkCategoryApplyBtn');
  const catInput = document.getElementById('bulkCategoryInput');

  const count = selectedItemKeys.size;
  if (countEl) countEl.textContent = String(count);

  const hasCategory = catInput ? catInput.value.trim().length > 0 : false;
  if (applyBtn) {
    applyBtn.disabled = count === 0 || !hasCategory;
  }
}

async function applyBulkCategory() {
  const catInput = document.getElementById('bulkCategoryInput');
  const applyBtn = document.getElementById('bulkCategoryApplyBtn');
  const applyText = document.getElementById('bulkCategoryApplyText');

  const rawCategory = (catInput?.value || '').trim();
  const keys = Array.from(selectedItemKeys);

  if (keys.length === 0) {
    showToast('Select at least one item first.', 'error');
    return;
  }
  if (!rawCategory) {
    showToast('Please enter or select a Category.', 'error');
    catInput?.focus();
    return;
  }

  const resolvedCategory = resolveCategoryBeforeSave(rawCategory);
  if (resolvedCategory === null) {
    catInput?.focus();
    return;
  }
  const newCategory = normalizeCategoryName(resolvedCategory);
  if (catInput) catInput.value = newCategory;

  if (applyBtn) applyBtn.disabled = true;
  if (applyText) applyText.textContent = 'Updating SKUs...';

  const itemByKey = new Map();
  allItems.forEach((it) => {
    if (it && it._key) itemByKey.set(it._key, it);
  });

  // Identify items that need a fresh category-matched numeric SKU
  const keysNeedingNewSku = [];
  keys.forEach((key) => {
    const it = itemByKey.get(key);
    const existingNum = String(it?.numeric_sku || '').trim();
    const origCat = String(it?.category || '').trim();
    if (shouldReallocateNumericSkuWeb(existingNum, origCat, newCategory)) {
      keysNeedingNewSku.push(key);
    }
  });

  const allocatedByKey = new Map();
  if (keysNeedingNewSku.length > 0) {
    const batchSkus = await allocateNumericSkuBatchWeb(newCategory, keysNeedingNewSku.length);
    if (!batchSkus || batchSkus.length !== keysNeedingNewSku.length) {
      showToast('Could not generate new SKUs for this category. Check internet connection and try again.', 'error');
      if (applyText) applyText.textContent = 'Apply';
      if (applyBtn) applyBtn.disabled = false;
      return;
    }
    keysNeedingNewSku.forEach((key, i) => {
      allocatedByKey.set(key, batchSkus[i]);
    });
  }

  if (applyText) applyText.textContent = 'Saving...';

  const now = Date.now();
  const basePath = window.currentDbPath || 'vijaya_holding/items';
  const multiUpdates = {};

  keys.forEach((key) => {
    multiUpdates[`${basePath}/${key}/category`] = newCategory;
    const newSku = allocatedByKey.get(key);
    if (newSku) {
      multiUpdates[`${basePath}/${key}/numeric_sku`] = newSku;
      multiUpdates[`${basePath}/${key}/sku`] = newSku;
      multiUpdates[`${basePath}/${key}/item_code`] = newSku;
      multiUpdates[`${basePath}/${key}/itemTag`] = newSku;
    }
    multiUpdates[`${basePath}/${key}/updated_at`] = now;
    multiUpdates[`${basePath}/${key}/updated_by`] = 'admin';
  });

  // 1. Update local state & cache immediately
  const keySet = new Set(keys);
  allItems.forEach((it) => {
    if (keySet.has(it._key)) {
      it.category = newCategory;
      const newSku = allocatedByKey.get(it._key);
      if (newSku) {
        it.numeric_sku = newSku;
        it.sku = newSku;
        it.item_code = newSku;
        it.itemTag = newSku;
      }
      it.updated_at = now;
      it.updated_by = 'admin';
    }
  });
  safeCacheItems(allItems);
  populateCategoryDropdown();

  const skuCountNote = allocatedByKey.size > 0
    ? ` (${allocatedByKey.size} SKU${allocatedByKey.size === 1 ? '' : 's'} updated)`
    : '';

  const finishSuccess = () => {
    showToast(`Applied "${newCategory}" to ${keys.length} item${keys.length === 1 ? '' : 's'}${skuCountNote}!`, 'success');
    if (applyText) applyText.textContent = 'Apply';
    toggleBulkCategoryMode(false);
    applyFilters();
  };

  const fallbackRestMultiPatch = async () => {
    try {
      const res = await rtdbFetch('/.json', {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(multiUpdates),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      finishSuccess();
    } catch (err) {
      console.error('Bulk category REST fallback failed:', err);
      showToast('Updated locally, but server sync had an issue. Please refresh.', 'error');
      if (applyText) applyText.textContent = 'Apply';
      if (applyBtn) applyBtn.disabled = false;
      applyFilters();
    }
  };

  // 2. Atomic single multi-path update to Firebase RTDB
  if (firebaseDb) {
    try {
      await firebaseDb.ref().update(multiUpdates);
      finishSuccess();
    } catch (err) {
      console.warn('Firebase SDK bulk update failed, trying REST fallback:', err);
      await fallbackRestMultiPatch();
    }
  } else {
    await fallbackRestMultiPatch();
  }
}

// --------------------------------------------------------------------------
// ADD ITEM MODAL LOGIC
// --------------------------------------------------------------------------
function openAddModal() {
  const form = document.getElementById('addForm');
  if (form) form.reset();

  const photoInput = document.getElementById('addPhotoInput');
  if (photoInput) photoInput.value = '';
  document.getElementById('addPhotoUrl').value = '';

  const img = document.getElementById('addImagePreview');
  const placeholder = document.getElementById('addImagePlaceholder');
  const removeBtn = document.getElementById('addRemovePhotoBtn');
  if (img) {
    img.src = '';
    img.classList.add('hidden');
  }
  if (placeholder) placeholder.classList.remove('hidden');
  if (removeBtn) removeBtn.classList.add('hidden');

  const note = document.getElementById('addImageSizeNote');
  if (note) {
    note.textContent = "JPG, PNG, or WebP. Automatically compressed & uploaded to Cloud Storage.";
    note.className = "text-[11px] text-slate-400";
  }

  // Leave SKU empty by default (optional; user can click Auto-Generate if needed)
  const skuInput = document.getElementById('addSku');
  if (skuInput) skuInput.value = '';

  // Ensure categories are loaded into datalist
  populateCategoryDropdown();

  // Reset submit button state
  const btn = document.getElementById('addSubmitBtn');
  const btnText = document.getElementById('addSubmitBtnText');
  if (btn) btn.disabled = false;
  if (btnText) btnText.textContent = "Add Item to Inventory";

  document.getElementById('addModal').classList.remove('hidden');
  lucide.createIcons();
  setTimeout(() => {
    const nameField = document.getElementById('addItemName');
    if (nameField) nameField.focus();
  }, 100);
}

function closeAddModal() {
  const modal = document.getElementById('addModal');
  if (modal) modal.classList.add('hidden');
}

function generateUniqueSku() {
  const existingSkus = new Set(allItems.map((it) => String(it.sku || it.item_code || it.itemTag || '').trim().toUpperCase()));
  let candidate = '';
  let attempts = 0;
  do {
    const num = Math.floor(1000 + Math.random() * 90000);
    candidate = `SKU-${num}`;
    attempts++;
  } while (existingSkus.has(candidate.toUpperCase()) && attempts < 100);

  const skuInput = document.getElementById('addSku');
  if (skuInput) {
    skuInput.value = candidate;
  }
  return candidate;
}

function addRemovePhoto() {
  document.getElementById('addPhotoUrl').value = '';
  const img = document.getElementById('addImagePreview');
  const placeholder = document.getElementById('addImagePlaceholder');
  const removeBtn = document.getElementById('addRemovePhotoBtn');
  const fileInput = document.getElementById('addPhotoInput');

  if (img) {
    img.src = '';
    img.classList.add('hidden');
  }
  if (placeholder) placeholder.classList.remove('hidden');
  if (removeBtn) removeBtn.classList.add('hidden');
  if (fileInput) fileInput.value = '';

  const note = document.getElementById('addImageSizeNote');
  if (note) {
    note.textContent = "Photo removed.";
    note.className = "text-[11px] text-slate-400";
  }
}

async function handleAddImageUpload(e) {
  const file = e.target.files[0];
  if (!file) return;

  const note = document.getElementById('addImageSizeNote');
  const img = document.getElementById('addImagePreview');
  const placeholder = document.getElementById('addImagePlaceholder');
  const removeBtn = document.getElementById('addRemovePhotoBtn');

  if (note) {
    note.textContent = "⏳ Processing photo...";
    note.className = "text-[11px] text-blue-600 font-medium";
  }
  showToast("Processing photo...", "info");

  compressImageFileToMax200Kb(file, async (compressedBase64, sizeKb) => {
    if (img) {
      img.src = compressedBase64;
      img.classList.remove('hidden');
    }
    if (placeholder) placeholder.classList.add('hidden');
    if (removeBtn) removeBtn.classList.remove('hidden');

    document.getElementById('addPhotoUrl').value = compressedBase64;
    if (note) {
      note.textContent = `✓ Photo ready (${sizeKb} KB) - saves to Firestore`;
      note.className = "text-[11px] text-emerald-600 font-medium";
    }
    showToast("Photo ready. Will be saved to Firestore on item create.", "info");
  });
}

function normalizeCategoryName(raw) {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return '';
  let s = trimmed.toUpperCase();
  s = s.replace(/\bA\s*\/\s*C\b/g, 'AC');
  s = s.replace(/'S\b/g, 'S');
  s = s.replace(/[.,;:'"!?`~]+/g, ' ');
  s = s.replace(/\s*\/\s*/g, '/');
  s = s.replace(/\s+/g, ' ').trim();
  return s;
}

function categoryComparisonKey(raw) {
  const s = normalizeCategoryName(raw);
  if (!s) return '';
  const words = s.split(' ');
  const last = words[words.length - 1];
  if (last.length > 3 && last.endsWith('S') && !/(SS|US|IS|ICS)$/.test(last)) {
    words[words.length - 1] = last.slice(0, -1);
  }
  return words.join('').replace(/[^A-Z0-9]/g, '');
}

function levenshteinDist(a, b) {
  if (a === b) return 0;
  if (!a.length) return b.length;
  if (!b.length) return a.length;
  let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
  let curr = new Array(b.length + 1).fill(0);
  for (let i = 1; i <= a.length; i++) {
    curr[0] = i;
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      curr[j] = Math.min(curr[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost);
    }
    [prev, curr] = [curr, prev];
  }
  return prev[b.length];
}

function resolveCategoryBeforeSave(rawInput) {
  const norm = normalizeCategoryName(rawInput);
  if (!norm) return '';

  const existingSet = new Set();
  const byComp = new Map();
  (allItems || []).forEach((it) => {
    const en = normalizeCategoryName(it.category || '');
    if (!en) return;
    existingSet.add(en);
    const ck = categoryComparisonKey(en);
    if (ck && !byComp.has(ck)) byComp.set(ck, en);
  });

  if (existingSet.has(norm)) return norm;
  const ck = categoryComparisonKey(norm);
  if (ck && byComp.has(ck)) return byComp.get(ck);

  let bestMatch = null;
  let bestScore = 0;
  existingSet.forEach((cand) => {
    const cck = categoryComparisonKey(cand);
    const maxLen = Math.max(norm.length, cand.length);
    const rawScore = 1 - levenshteinDist(norm, cand) / maxLen;
    const dist = levenshteinDist(ck, cck);
    const compScore = cck.length && ck.length ? 1 - dist / Math.max(ck.length, cck.length) : 0;
    const score = Math.max(rawScore, compScore);
    const isClose =
      (norm.length <= 5 && dist <= 2 && score >= 0.5) ||
      (norm.length > 5 && score >= 0.72) ||
      (dist <= 2 && Math.min(norm.length, cand.length) >= 4);
    if (isClose && score > bestScore) {
      bestScore = score;
      bestMatch = cand;
    }
  });

  if (bestMatch) {
    const useExisting = confirm(
      `Similar category "${bestMatch}" already exists!\n\nClick OK to use "${bestMatch}", or Cancel to keep "${norm}" as a new category.`
    );
    return useExisting ? bestMatch : norm;
  }

  const createNew = confirm(
    `"${norm}" is a new category.\n\nPlease double-check spelling and click OK to create it, or Cancel to edit.`
  );
  return createNew ? norm : null;
}

function rtdbCategoryKeyWeb(rawCategory) {
  const norm = normalizeCategoryName(rawCategory);
  if (!norm) return 'UNCATEGORIZED';
  const safe = norm.replace(/[.#$\[\]\/]+/g, '_').replace(/\s+/g, ' ').trim();
  return safe || 'UNCATEGORIZED';
}

function formatNumericSkuWeb(categoryCode, seq) {
  return String(categoryCode || '000').trim().padStart(3, '0') + String(seq).padStart(4, '0');
}

function shouldReallocateNumericSkuWeb(existingNumericSku, originalCategory, newCategory) {
  const existing = String(existingNumericSku || '').trim();
  const newKey = rtdbCategoryKeyWeb(newCategory);
  if (!existing) return true;
  const oldKey = rtdbCategoryKeyWeb(originalCategory);
  if (oldKey !== newKey) return true;
  // Self-heal previously mismatched 000xxxx (UNCATEGORIZED) SKUs when item has a real category
  if (existing.startsWith('000') && newKey !== 'UNCATEGORIZED') return true;
  return false;
}

function shouldSyncPrimarySkuWeb(existingSku, oldNumericSku, categoryChanged) {
  if (categoryChanged) return true;
  const cleanSku = String(existingSku || '').trim();
  if (!cleanSku) return true;
  const cleanOldNum = String(oldNumericSku || '').trim();
  if (cleanOldNum && cleanSku === cleanOldNum) return true;
  if (/^\d{7}$/.test(cleanSku)) return true;
  return false;
}

let webNumericSkuPreviewTimer = null;
function scheduleWebNumericSkuPreview() {
  clearTimeout(webNumericSkuPreviewTimer);
  webNumericSkuPreviewTimer = setTimeout(async () => {
    const catEl = document.getElementById('addCategory');
    const outEl = document.getElementById('addNumericSku');
    if (!catEl || !outEl || !firebaseDb) return;
    const preview = await previewNextNumericSkuWeb(catEl.value);
    if (preview) outEl.value = preview;
  }, 300);
}

let editOriginalCategory = '';
let editOriginalNumericSku = '';
let webEditNumericSkuPreviewTimer = null;

function setEditNumericSkuVisualState(mode, displayValue, hintText) {
  const outEl = document.getElementById('editNumericSku');
  const hintEl = document.getElementById('editNumericSkuHint');
  if (!outEl) return;

  outEl.value = displayValue;
  if (mode === 'updating') {
    outEl.className = 'w-full px-3 py-2 bg-amber-50 border border-amber-300 text-amber-900 rounded-lg text-xs font-mono font-bold tracking-wider cursor-default';
    if (hintEl) {
      hintEl.textContent = hintText || 'SKU will update for the new category on Save';
      hintEl.classList.remove('hidden');
    }
  } else {
    outEl.className = 'w-full px-3 py-2 bg-teal-50 border border-teal-200 text-teal-900 rounded-lg text-xs font-mono font-bold tracking-wider cursor-default';
    if (hintEl) {
      hintEl.textContent = '';
      hintEl.classList.add('hidden');
    }
  }
}

function scheduleWebEditNumericSkuPreview() {
  clearTimeout(webEditNumericSkuPreviewTimer);
  const catEl = document.getElementById('editCategory');
  const outEl = document.getElementById('editNumericSku');
  if (!catEl || !outEl) return;

  const newCat = catEl.value;
  const needsUpdate = shouldReallocateNumericSkuWeb(
    editOriginalNumericSku,
    editOriginalCategory,
    newCat
  );

  if (!needsUpdate) {
    setEditNumericSkuVisualState('locked', editOriginalNumericSku || '');
    return;
  }

  if (editOriginalNumericSku) {
    setEditNumericSkuVisualState(
      'updating',
      `${editOriginalNumericSku} → Calculating...`,
      'SKU will update to match the new category on Save'
    );
  }

  webEditNumericSkuPreviewTimer = setTimeout(async () => {
    const preview = await previewNextNumericSkuWeb(catEl.value);
    // Re-check in case user changed category while preview was loading
    const stillNeedsUpdate = shouldReallocateNumericSkuWeb(
      editOriginalNumericSku,
      editOriginalCategory,
      catEl.value
    );
    if (!stillNeedsUpdate) {
      setEditNumericSkuVisualState('locked', editOriginalNumericSku || '');
      return;
    }
    if (editOriginalNumericSku) {
      setEditNumericSkuVisualState(
        'updating',
        preview ? `${editOriginalNumericSku} → ${preview}` : `${editOriginalNumericSku} → Auto on Save`,
        'SKU will update to match the new category on Save'
      );
    } else if (preview) {
      setEditNumericSkuVisualState(
        'updating',
        preview,
        'New SKU will be assigned on Save'
      );
    }
  }, 300);
}

async function previewNextNumericSkuWeb(rawCategory) {
  if (!firebaseDb) return '';
  try {
    const ckey = rtdbCategoryKeyWeb(rawCategory);
    const rootRef = firebaseDb.ref('vijaya_holding/category_codes');
    const snap = await rootRef.child(ckey).once('value');
    const val = snap.val();
    if (val && typeof val === 'object' && val.code) {
      const nextSeq = (parseInt(val.last_seq, 10) || 0) + 1;
      return formatNumericSkuWeb(val.code, nextSeq);
    }
    if (ckey === 'UNCATEGORIZED') return formatNumericSkuWeb('000', 1);
    const metaSnap = await rootRef.child('_meta/last_category_code').once('value');
    const lastCat = parseInt(metaSnap.val(), 10) || 0;
    return formatNumericSkuWeb(String(lastCat + 1), 1);
  } catch (e) {
    return '';
  }
}

async function allocateNumericSkuBatchWeb(rawCategory, count) {
  const safeCount = Math.max(1, parseInt(count, 10) || 1);
  if (!firebaseDb) return [];
  const normName = normalizeCategoryName(rawCategory);
  const ckey = rtdbCategoryKeyWeb(normName);
  const displayName = normName || 'UNCATEGORIZED';
  try {
    const rootRef = firebaseDb.ref('vijaya_holding/category_codes');
    let allocatedList = [];
    const tx = await rootRef.transaction((current) => {
      const root = current && typeof current === 'object' ? { ...current } : {};
      const meta = root._meta && typeof root._meta === 'object' ? { ...root._meta } : {};
      let lastCategoryCode = parseInt(meta.last_category_code, 10) || 0;
      Object.keys(root).forEach((k) => {
        if (k !== '_meta' && root[k] && typeof root[k] === 'object') {
          const ec = parseInt(root[k].code, 10) || 0;
          if (ec > lastCategoryCode) lastCategoryCode = ec;
        }
      });

      let catCode = '';
      let startSeq = 1;
      if (root[ckey] && typeof root[ckey] === 'object') {
        const entry = { ...root[ckey] };
        catCode = String(entry.code || '').trim();
        if (!catCode) {
          if (ckey === 'UNCATEGORIZED') {
            catCode = '000';
          } else {
            lastCategoryCode += 1;
            catCode = String(lastCategoryCode).padStart(3, '0');
          }
        }
        startSeq = (parseInt(entry.last_seq, 10) || 0) + 1;
        entry.code = catCode.padStart(3, '0');
        entry.name = entry.name || displayName;
        entry.last_seq = startSeq + safeCount - 1;
        root[ckey] = entry;
      } else {
        if (ckey === 'UNCATEGORIZED') {
          catCode = '000';
        } else {
          lastCategoryCode += 1;
          catCode = String(lastCategoryCode).padStart(3, '0');
        }
        startSeq = 1;
        root[ckey] = {
          code: catCode,
          name: displayName,
          last_seq: startSeq + safeCount - 1,
        };
      }

      meta.last_category_code = lastCategoryCode;
      root._meta = meta;
      allocatedList = [];
      for (let i = 0; i < safeCount; i++) {
        allocatedList.push(formatNumericSkuWeb(catCode, startSeq + i));
      }
      return root;
    });
    return tx && tx.committed ? allocatedList : [];
  } catch (e) {
    console.warn('allocateNumericSkuBatchWeb error:', e);
    return [];
  }
}

async function allocateNextNumericSkuWeb(rawCategory) {
  const batch = await allocateNumericSkuBatchWeb(rawCategory, 1);
  return batch.length > 0 ? batch[0] : '';
}

async function saveNewItem(e) {
  e.preventDefault();

  const itemName = document.getElementById('addItemName').value.trim();
  const sku = document.getElementById('addSku').value.trim();
  const rawQty = document.getElementById('addQuantity').value.trim();
  const rawPrice = document.getElementById('addPrice').value.trim();
  let rawPhoto = document.getElementById('addPhotoUrl').value.trim();

  if (!itemName) {
    showToast("Item name is required", "error");
    document.getElementById('addItemName').focus();
    return;
  }

  const rawCategoryInput = document.getElementById('addCategory').value.trim();
  if (rawCategoryInput) {
    const resolvedCat = resolveCategoryBeforeSave(rawCategoryInput);
    if (resolvedCat === null) {
      document.getElementById('addCategory').focus();
      return;
    }
    document.getElementById('addCategory').value = resolvedCat;
  }

  // Check if SKU already exists (only if a SKU was provided)
  if (sku) {
    const existingItem = allItems.find(it => String(it.sku || it.item_code || it.itemTag || '').trim().toLowerCase() === sku.toLowerCase());
    if (existingItem) {
      const proceed = confirm(`An item with SKU "${sku}" already exists ("${existingItem.item_name}"). Do you still want to proceed?`);
      if (!proceed) return;
    }
  }

  const submitBtn = document.getElementById('addSubmitBtn');
  const submitText = document.getElementById('addSubmitBtnText');
  if (submitBtn) submitBtn.disabled = true;
  if (submitText) submitText.textContent = "Adding item...";

  const targetPath = window.currentDbPath || 'vijaya_holding/items';
  let newKey = '';

  if (firebaseDb) {
    try {
      const newRef = firebaseDb.ref(targetPath).push();
      newKey = newRef.key;
    } catch (kErr) {
      newKey = 'item_' + Date.now();
    }
  } else {
    newKey = 'item_' + Date.now();
  }

  // Save photo to Cloud Firestore under collection 'item_photos/$newKey' and link in RTDB
  if (rawPhoto && (rawPhoto.startsWith('data:image/') || rawPhoto.startsWith('/9j/') || rawPhoto.startsWith('iVBORw0KGgo') || rawPhoto.length > 500)) {
    try {
      if (submitText) submitText.textContent = "Saving photo to Firestore...";
      const firestoreUri = await saveImageToFirestore(rawPhoto, newKey);
      if (firestoreUri) {
        rawPhoto = firestoreUri;
        document.getElementById('addPhotoUrl').value = firestoreUri;
      }
    } catch (fsErr) {
      console.warn("Firestore upload during create notice:", fsErr);
    }
  }

  const qtyNum = parseFloat(rawQty) || 0;
  const priceNum = parseFloat(rawPrice.replace(/[^0-9.]/g, '')) || 0;
  const workInVal = document.getElementById('addWorkInPrice').value.trim();
  const priorityVal = document.getElementById('addPriorityPrice').value.trim();
  const techVal = document.getElementById('addTechnicianPrice').value.trim();
  const categoryVal = normalizeCategoryName(document.getElementById('addCategory').value) || 'GENERAL';
  const numericSkuVal = await allocateNextNumericSkuWeb(categoryVal);
  const addNumInput = document.getElementById('addNumericSku');
  if (addNumInput && numericSkuVal) addNumInput.value = numericSkuVal;
  const subCategoryVal = document.getElementById('addSubCategory').value.trim();
  const modelVal = document.getElementById('addModel').value.trim();
  const locationVal = document.getElementById('addLocation').value.trim();
  const uomVal = document.getElementById('addUom').value || 'Pcs';
  const optionsVal = document.getElementById('addOptions').value.trim();
  const descVal = document.getElementById('addDescription').value.trim();
  const timestamp = Date.now();

  const finalNewSku = numericSkuVal || sku;
  const newItemPayload = {
    _key: newKey,
    id: newKey,
    _id: newKey,
    item_name: itemName,
    itemName: itemName,
    sku: finalNewSku,
    item_code: finalNewSku,
    itemTag: finalNewSku,
    ...(numericSkuVal ? { numeric_sku: numericSkuVal } : {}),
    category: categoryVal,
    sub_category: subCategoryVal,
    model: modelVal,
    itemModel: modelVal,
    location: locationVal,
    quantity: rawQty,
    itemQuantity: qtyNum,
    uom: uomVal,
    price: rawPrice,
    itemRetailPrice: priceNum,
    work_in_price: workInVal,
    priority_price: priorityVal,
    technician_price: techVal,
    itemsPeriodPrice: {
      'Retail': priceNum,
      'Work-In': parseFloat(workInVal) || 0,
      'Priority': parseFloat(priorityVal) || 0,
      'Technician': parseFloat(techVal) || 0
    },
    options: optionsVal,
    item_options: optionsVal,
    option_1: optionsVal,
    description: descVal,
    itemDescription: descVal,
    photo_url: rawPhoto,
    timestamp: timestamp,
    created_at: timestamp,
    updated_at: timestamp,
    created_by: getAuthenticatedUserName(),
    created_by_uid: getAuthenticatedUserId(),
    updated_by: getAuthenticatedUserName(),
    updated_by_uid: getAuthenticatedUserId()
  };

  // 1. Add to local allItems array at index 0 (newest item at the top)
  allItems.unshift(newItemPayload);
  totalDbCount = allItems.length;
  safeCacheItems(allItems);
  populateCategoryDropdown();
  currentPage = 1; // reset to first page so the user sees their new item right away!
  applyFilters(false);

  // 2. Sync to Firebase RTDB
  const syncItemToFirebase = async () => {
    try {
      if (firebaseDb) {
        await firebaseDb.ref(`${targetPath}/${newKey}`).set(newItemPayload);
      } else {
        const res = await rtdbFetch(`/${targetPath}/${newKey}.json`, {
          method: 'PUT',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(newItemPayload)
        });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
      }
      if (qtyNum > 0) {
        logWebStockChange({
          itemKey: newKey,
          itemName: itemName,
          sku: finalNewSku,
          previousQty: 0,
          newQty: qtyNum,
          category: categoryVal,
          model: modelVal,
          location: locationVal,
          reason: 'New Item Creation (Web)',
          user: getAuthenticatedUserName(),
          userId: getAuthenticatedUserId(),
        });
      }
      showToast(`"${itemName}" added to inventory successfully!`, "success");
    } catch (saveErr) {
      console.warn("Firebase create sync notice:", saveErr);
      showToast("Item added locally (sync queued)", "info");
    } finally {
      if (submitBtn) submitBtn.disabled = false;
      if (submitText) submitText.textContent = "Add Item to Inventory";
      closeAddModal();
    }
  };

  await syncItemToFirebase();
}

async function logWebStockChange({
  itemKey,
  itemName,
  sku = '',
  previousQty = 0,
  newQty = 0,
  category = '',
  model = '',
  location = '',
  reason = '',
  user = '',
  userId = '',
}) {
  const prev = Number(previousQty) || 0;
  const next = Number(newQty) || 0;
  if (prev === next) return;

  const actorName = String(user || '').trim() || getAuthenticatedUserName();
  const actorUid = String(userId || '').trim() || getAuthenticatedUserId();
  const diff = next - prev;
  const isAddition = diff > 0;
  const absQty = Math.abs(diff);
  const now = Date.now();
  const finalReason = reason || (isAddition ? 'Stock Added (Web)' : 'Stock Deducted (Web)');
  const locSuffix = location ? `. Location: ${location}` : '';
  const details = isAddition
    ? `Stock increased: ${prev} ➔ ${next} (+${absQty} units) by ${actorName}. Reason: ${finalReason}${locSuffix}`
    : `Stock decreased: ${prev} ➔ ${next} (-${absQty} units) by ${actorName}. Reason: ${finalReason}${locSuffix}`;

  const payload = {
    action: isAddition ? 'STOCK_ADDED' : 'STOCK_DEDUCTED',
    type: isAddition ? 'STOCK_IN' : 'STOCK_OUT',
    item_key: itemKey,
    item_name: itemName || 'Item',
    sku: sku || '',
    category: category || '',
    model: model || '',
    previous_qty: prev,
    new_qty: next,
    qty_changed: absQty,
    quantity: absQty,
    user: actorName,
    user_name: actorName,
    user_id: actorUid,
    reason: finalReason,
    location: location || '',
    details: details,
    timestamp: now,
    created_at: now,
  };

  for (const node of ['vijaya_holding/stock_logs', 'vijaya_holding/activity_logs']) {
    try {
      if (firebaseDb) {
        await firebaseDb.ref(node).push(payload);
      } else {
        await rtdbFetch(`/${node}.json`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload),
        });
      }
    } catch (err) {
      console.warn(`Web stock log write notice (${node}):`, err);
    }
  }
}

// --------------------------------------------------------------------------
// QUICK PRICE EDITOR (4 TIERS - RETAIL, WORK-IN, PRIORITY, TECHNICIAN)
// --------------------------------------------------------------------------
let activeQuickPriceKey = null;
let quickPriceList = [];
let quickPriceIndex = -1;

function getActiveCatalogItems() {
  return (filteredItems && filteredItems.length > 0) ? filteredItems : allItems;
}

function openQuickPriceModal(keyOrItem) {
  const list = getActiveCatalogItems();
  let key = (typeof keyOrItem === 'string') ? keyOrItem : (keyOrItem ? keyOrItem._key : null);
  if (!key && keyOrItem && keyOrItem.sku) {
    const found = allItems.find(x => x.sku === keyOrItem.sku);
    if (found) key = found._key;
  }
  
  if (!key) {
    showToast("Item not found", "error");
    return;
  }

  quickPriceList = list;
  quickPriceIndex = list.findIndex(x => x._key === key);
  if (quickPriceIndex === -1) {
    // If not found in current filtered list, search allItems
    quickPriceIndex = allItems.findIndex(x => x._key === key);
    quickPriceList = allItems;
  }

  activeQuickPriceKey = key;
  populateQuickPriceModal(key);

  const modal = document.getElementById('quickPriceModal');
  if (modal) {
    modal.classList.remove('hidden');
    // Auto-focus and select Retail Price input for instant editing
    setTimeout(() => {
      const retailInput = document.getElementById('qpRetailPrice');
      if (retailInput) {
        retailInput.focus();
        retailInput.select();
      }
    }, 60);
  }
  lucide.createIcons();
}

function populateQuickPriceModal(key) {
  const item = allItems.find(it => it._key === key);
  if (!item) return;

  activeQuickPriceKey = key;
  document.getElementById('qpItemKey').value = key;
  document.getElementById('qpItemSku').textContent = item.numeric_sku || item.sku || item.item_code || 'No SKU';
  document.getElementById('qpItemName').textContent = item.item_name || 'Unnamed Item';
  document.getElementById('qpItemCategory').textContent = item.category || 'General';

  const qty = getItemQtyNumber(item);
  const uom = item.uom || '';
  document.getElementById('qpItemStock').textContent = `Stock: ${qty} ${uom}`.trim();

  // Photo preview
  const photo = item.photo_url || '';
  const photoSrc = formatPhotoSrc(photo);
  const img = document.getElementById('qpItemImg');
  const placeholder = document.getElementById('qpItemPlaceholder');
  if (photoSrc) {
    img.src = photoSrc;
    img.classList.remove('hidden');
    placeholder.classList.add('hidden');
  } else {
    img.src = '';
    img.classList.add('hidden');
    placeholder.classList.remove('hidden');
  }

  // Populate 4 pricing tiers
  const retailPrice = item.price || item.itemRetailPrice || '';
  document.getElementById('qpRetailPrice').value = retailPrice ? String(retailPrice) : '';
  document.getElementById('qpWorkInPrice').value = item.work_in_price ? String(item.work_in_price) : '';
  document.getElementById('qpPriorityPrice').value = item.priority_price ? String(item.priority_price) : '';
  document.getElementById('qpTechnicianPrice').value = item.technician_price ? String(item.technician_price) : '';

  // Badge count and Prev/Next button states
  const total = quickPriceList.length;
  const currentPos = (quickPriceIndex >= 0) ? (quickPriceIndex + 1) : 1;
  const badge = document.getElementById('qpIndexBadge');
  if (badge) badge.textContent = `${currentPos} / ${total}`;

  const prevBtn = document.getElementById('qpPrevBtn');
  const nextBtn = document.getElementById('qpNextBtn');
  if (prevBtn) prevBtn.disabled = (quickPriceIndex <= 0);
  if (nextBtn) nextBtn.disabled = (quickPriceIndex >= total - 1);
}

function navigateQuickPrice(delta) {
  if (!quickPriceList || quickPriceList.length === 0) return;
  const newIndex = quickPriceIndex + delta;
  if (newIndex >= 0 && newIndex < quickPriceList.length) {
    quickPriceIndex = newIndex;
    const nextItem = quickPriceList[newIndex];
    if (nextItem && nextItem._key) {
      populateQuickPriceModal(nextItem._key);
      const retailInput = document.getElementById('qpRetailPrice');
      if (retailInput) {
        retailInput.focus();
        retailInput.select();
      }
    }
  }
}

function closeQuickPriceModal() {
  const modal = document.getElementById('quickPriceModal');
  if (modal) modal.classList.add('hidden');
  activeQuickPriceKey = null;
}

async function saveQuickPrice(e, goNext = false) {
  if (e && e.preventDefault) e.preventDefault();

  const key = document.getElementById('qpItemKey').value || activeQuickPriceKey;
  if (!key) {
    showToast("Missing item key", "error");
    return;
  }

  const rawRetail = document.getElementById('qpRetailPrice').value.trim();
  const rawWorkIn = document.getElementById('qpWorkInPrice').value.trim();
  const rawPriority = document.getElementById('qpPriorityPrice').value.trim();
  const rawTech = document.getElementById('qpTechnicianPrice').value.trim();

  const cleanRetailNum = parseFloat(rawRetail.replace(/[^0-9.]/g, '')) || 0;

  const pricePayload = {
    price: rawRetail,
    itemRetailPrice: cleanRetailNum,
    work_in_price: rawWorkIn,
    priority_price: rawPriority,
    technician_price: rawTech,
    updated_at: Date.now(),
    updated_by: getAuthenticatedUserName(),
    updated_by_uid: getAuthenticatedUserId()
  };

  // 1. Update in local cache immediately
  const idx = allItems.findIndex(it => it._key === key);
  let updatedSku = 'Item';
  if (idx !== -1) {
    allItems[idx] = { ...allItems[idx], ...pricePayload };
    updatedSku = allItems[idx].sku || allItems[idx].item_code || allItems[idx].item_name || 'Item';
    safeCacheItems(allItems);
  }

  const fIdx = filteredItems.findIndex(it => it._key === key);
  if (fIdx !== -1) {
    filteredItems[fIdx] = { ...filteredItems[fIdx], ...pricePayload };
  }

  // 2. Re-render table or grid view smoothly
  const pageItems = getCurrentPageItems();
  if (currentViewMode === 'table') {
    renderTableView(pageItems.items);
  } else {
    renderGridView(pageItems.items);
  }
  renderKPIs();
  lucide.createIcons();

  // 3. Sync to Firebase Realtime Database
  const targetPath = `${window.currentDbPath || 'vijaya_holding/items'}/${key}`;
  if (firebaseDb) {
    firebaseDb.ref(targetPath).update(pricePayload).catch(err => {
      console.warn("RTDB price update fallback notice:", err);
      rtdbFetch(`/${targetPath}.json`, {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(pricePayload)
      }).catch(console.warn);
    });
  } else {
    rtdbFetch(`/${targetPath}.json`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(pricePayload)
    }).catch(console.warn);
  }

  showToast(`Prices saved for "${updatedSku}"!`, "success");

  // 4. Either move to next item or close
  if (goNext) {
    if (quickPriceIndex < quickPriceList.length - 1) {
      navigateQuickPrice(1);
    } else {
      closeQuickPriceModal();
      showToast("Completed! All items in current list updated.", "info");
    }
  } else {
    closeQuickPriceModal();
  }
}

function handleDrawerPriceClick() {
  if (activeDrawerItem && activeDrawerItem._key) {
    const key = activeDrawerItem._key;
    closeDetailDrawer();
    openQuickPriceModal(key);
  }
}

// --------------------------------------------------------------------------
// EDIT MODAL LOGIC ("only can edit data")
// --------------------------------------------------------------------------
function switchEditModalView(view) {
  const active = view === 'stock' || view === 'confirm' ? view : 'edit';
  document.getElementById('editModalHeaderEdit')?.classList.toggle('hidden', active !== 'edit');
  document.getElementById('editModalHeaderStock')?.classList.toggle('hidden', active !== 'stock');
  document.getElementById('editModalHeaderConfirm')?.classList.toggle('hidden', active !== 'confirm');

  document.getElementById('editForm')?.classList.toggle('hidden', active !== 'edit');
  document.getElementById('webStockInOutView')?.classList.toggle('hidden', active !== 'stock');
  document.getElementById('webStockConfirmView')?.classList.toggle('hidden', active !== 'confirm');

  const modalOverlay = document.getElementById('editModal');
  const modalCard = document.getElementById('editModalCard');
  if (modalOverlay && modalCard) {
    const isHidden = modalOverlay.classList.contains('hidden');
    if (active === 'edit') {
      modalOverlay.className = `${isHidden ? 'hidden ' : ''}fixed inset-0 z-50 flex items-center justify-center p-0 sm:p-4 bg-slate-900/40 backdrop-blur-xs transition-opacity`;
      modalCard.className = 'w-full h-full sm:h-auto sm:max-h-[92vh] max-w-3xl bg-white sm:rounded-2xl shadow-2xl border border-slate-200 overflow-hidden flex flex-col';
    } else if (active === 'stock') {
      modalOverlay.className = `${isHidden ? 'hidden ' : ''}fixed inset-0 z-50 flex items-center justify-center p-2 sm:p-4 bg-slate-900/40 backdrop-blur-xs transition-opacity`;
      modalCard.className = 'w-full max-w-lg max-h-[92vh] bg-white rounded-2xl shadow-2xl border border-slate-200 overflow-hidden flex flex-col';
    } else {
      modalOverlay.className = `${isHidden ? 'hidden ' : ''}fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/40 backdrop-blur-xs transition-opacity`;
      modalCard.className = 'w-full max-w-sm max-h-[92vh] bg-white rounded-2xl shadow-2xl border border-slate-200 overflow-hidden flex flex-col';
    }
  }
  lucide.createIcons();
}

function openEditModal(key) {
  const item = allItems.find((it) => it._key === key);
  if (!item) {
    showToast("Item not found", "error");
    return;
  }

  // Close Detail Drawer if open so modals never stack on top of drawers
  const drawer = document.getElementById('detailDrawer');
  if (drawer && !drawer.classList.contains('hidden')) {
    closeDetailDrawer();
  }

  // Ensure any prior stock panel state is cleanly reset to the Edit Item view
  if (typeof detachWebStockModalListeners === 'function') {
    detachWebStockModalListeners(true);
  }
  switchEditModalView('edit');

  editOriginalCategory = String(item.category || '').trim();
  editOriginalNumericSku = String(item.numeric_sku || '').trim();

  document.getElementById('editModalKeyBadge').textContent = key;
  document.getElementById('editItemKey').value = key;
  document.getElementById('editItemName').value = item.item_name || '';
  document.getElementById('editSku').value = item.sku || item.item_code || '';
  setEditNumericSkuVisualState('locked', editOriginalNumericSku);
  document.getElementById('editCategory').value = item.category || '';
  document.getElementById('editSubCategory').value = item.sub_category || '';
  document.getElementById('editModel').value = item.model || '';
  document.getElementById('editLocation').value = item.location || '';
  document.getElementById('editQuantity').value = item.quantity || item.itemQuantity || '0';
  document.getElementById('editUom').value = item.uom || '';
  document.getElementById('editPrice').value = item.price || item.itemRetailPrice || '0';
  document.getElementById('editWorkInPrice').value = item.work_in_price || '';
  document.getElementById('editPriorityPrice').value = item.priority_price || '';
  document.getElementById('editTechnicianPrice').value = item.technician_price || '';
  document.getElementById('editOptions').value = item.options || item.item_options || item.option_1 || '';
  document.getElementById('editDescription').value = item.description || '';
  document.getElementById('editPhotoUrl').value = item.photo_url || '';

  if (shouldReallocateNumericSkuWeb(editOriginalNumericSku, editOriginalCategory, item.category || '')) {
    scheduleWebEditNumericSkuPreview();
  }

  previewPhotoInput(item.photo_url || '');
  const note = document.getElementById('imageSizeNote');
  if (note) {
    note.textContent = "Select a JPG, PNG, or WebP photo to update this item's image.";
    note.className = "text-[11px] text-slate-400";
  }

  updateEditModalApprovalBanner(item);

  document.getElementById('editModal').classList.remove('hidden');
  lucide.createIcons();
}

function closeEditModal() {
  if (typeof webStockState !== 'undefined' && webStockState.isSubmitting) return;
  if (typeof detachWebStockModalListeners === 'function') {
    detachWebStockModalListeners(true);
  }
  switchEditModalView('edit');
  document.getElementById('editModal').classList.add('hidden');
}

function previewPhotoInput(rawUrl) {
  const img = document.getElementById('editImagePreview');
  const placeholder = document.getElementById('editImagePlaceholder');
  const removeBtn = document.getElementById('removePhotoBtn');
  const url = formatPhotoSrc(rawUrl);

  if (url) {
    img.src = url;
    img.onload = () => {
      img.classList.remove('hidden');
      placeholder.classList.add('hidden');
      if (removeBtn) removeBtn.classList.remove('hidden');
    };
    img.onerror = () => {
      img.classList.add('hidden');
      placeholder.classList.remove('hidden');
      if (removeBtn) removeBtn.classList.add('hidden');
    };
  } else {
    img.src = '';
    img.classList.add('hidden');
    placeholder.classList.remove('hidden');
    if (removeBtn) removeBtn.classList.add('hidden');
  }
}

function removePhoto() {
  document.getElementById('editPhotoUrl').value = '';
  previewPhotoInput('');
  const note = document.getElementById('imageSizeNote');
  if (note) {
    note.textContent = "Photo removed. Click Save Changes to apply.";
    note.className = "text-[11px] text-amber-600 font-medium";
  }
}

function compressImageFileToMax200Kb(file, callback) {
  const reader = new FileReader();
  reader.onload = (e) => {
    const img = new Image();
    img.onload = () => {
      let width = img.width;
      let height = img.height;
      const maxDim = 600;

      if (width > maxDim || height > maxDim) {
        if (width > height) {
          height = Math.round((height * maxDim) / width);
          width = maxDim;
        } else {
          width = Math.round((width * maxDim) / height);
          height = maxDim;
        }
      }

      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const ctx = canvas.getContext('2d');
      ctx.drawImage(img, 0, 0, width, height);

      let quality = 0.75;
      let dataUrl = canvas.toDataURL('image/jpeg', quality);
      const maxChars = 200 * 1024; // 200 KB in characters

      while (dataUrl.length > maxChars && quality > 0.3) {
        quality -= 0.15;
        dataUrl = canvas.toDataURL('image/jpeg', quality);
      }

      if (dataUrl.length > maxChars) {
        canvas.width = Math.round(width * 0.7);
        canvas.height = Math.round(height * 0.7);
        ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
        dataUrl = canvas.toDataURL('image/jpeg', 0.5);
      }

      const finalKb = Math.round(dataUrl.length / 1024);
      callback(dataUrl, finalKb);
    };
    img.src = e.target.result;
  };
  reader.readAsDataURL(file);
}

// --------------------------------------------------------------------------
// FIREBASE STORAGE IMAGE UPLOAD HELPERS
// --------------------------------------------------------------------------
function base64ToBlob(base64Data, defaultType = 'image/jpeg') {
  if (!base64Data || typeof base64Data !== 'string') return null;
  try {
    let contentType = defaultType;
    const match = base64Data.match(/^data:([^;]+);base64,/);
    if (match) {
      contentType = match[1];
    }
    const clean = base64Data.replace(/^data:[^;]+;base64,/, '').trim();
    const byteCharacters = atob(clean);
    const byteNumbers = new Array(byteCharacters.length);
    for (let i = 0; i < byteCharacters.length; i++) {
      byteNumbers[i] = byteCharacters.charCodeAt(i);
    }
    const byteArray = new Uint8Array(byteNumbers);
    return new Blob([byteArray], { type: contentType });
  } catch (err) {
    console.warn("base64ToBlob conversion notice:", err);
    return null;
  }
}

async function uploadImageToFirebaseStorage(blob, itemKey) {
  if (!firebaseStorage) {
    throw new Error("Firebase Storage SDK is not initialized");
  }
  const cleanKey = (itemKey || 'item').replace(/[^a-zA-Z0-9_-]/g, '_');
  const filename = `item_photos/${cleanKey}_${Date.now()}.jpg`;
  const storageRef = firebaseStorage.ref(filename);
  const metadata = {
    contentType: blob.type || 'image/jpeg',
    cacheControl: 'public, max-age=31536000'
  };

  const uploadTask = await storageRef.put(blob, metadata);
  const downloadUrl = await uploadTask.ref.getDownloadURL();
  return downloadUrl;
}

async function handleImageUpload(e) {
  const file = e.target.files[0];
  if (!file) return;

  const key = document.getElementById('editItemKey').value || 'new_item';
  const note = document.getElementById('imageSizeNote');

  showToast("Processing photo...", "info");

  compressImageFileToMax200Kb(file, async (compressedBase64, sizeKb) => {
    // Show immediate local preview
    previewPhotoInput(compressedBase64);

    if (note) {
      note.textContent = "⏳ Saving photo to Firestore...";
      note.className = "text-[11px] text-blue-600 font-medium";
    }

    try {
      const firestoreUri = await saveImageToFirestore(compressedBase64, key);
      if (firestoreUri) {
        document.getElementById('editPhotoUrl').value = firestoreUri;
        if (note) {
          note.textContent = `✓ Photo saved to Firestore (${sizeKb} KB)`;
          note.className = "text-[11px] text-emerald-600 font-medium";
        }
        showToast("Photo saved to Firestore!", "success");
        return;
      }
    } catch (fsErr) {
      console.warn("Firestore upload notice:", fsErr);
    }

    // Direct fallback
    document.getElementById('editPhotoUrl').value = compressedBase64;
    if (note) {
      note.textContent = `✓ Photo attached (${sizeKb} KB)`;
      note.className = "text-[11px] text-emerald-600 font-medium";
    }
    showToast("Photo attached.", "info");
  });
}

async function optimizeExistingDatabaseImages() {
  if (!firebaseDb) {
    showToast("Server connection offline", "error");
    return;
  }
  const btn = document.getElementById('optimizeBtn');
  if (btn) btn.disabled = true;

  // Find items with raw base64 photos in database
  const base64Items = allItems.filter((it) => it.photo_url && (it.photo_url.startsWith('data:image/') || it.photo_url.startsWith('/9j/') || (it.photo_url.length > 500 && !it.photo_url.startsWith('http') && !it.photo_url.startsWith('firestore://'))));

  if (base64Items.length === 0) {
    showToast("All items have optimized photos!", "success");
    if (btn) btn.disabled = false;
    return;
  }

  if (!confirm(`Found ${base64Items.length} photos to optimize to Firestore. Proceed?`)) {
    if (btn) btn.disabled = false;
    return;
  }

  showToast(`Saving ${base64Items.length} photos to Firestore...`, "info");
  let migratedCount = 0;

  for (const item of base64Items) {
    try {
      let firestoreUri = await saveImageToFirestore(item.photo_url, item._key);

      if (firestoreUri) {
        const targetPath = `${window.currentDbPath || 'vijaya_holding/items'}/${item._key}`;
        await firebaseDb.ref(targetPath).update({
          photo_url: firestoreUri,
          updated_at: Date.now()
        });

        item.photo_url = firestoreUri;
        migratedCount++;
      }
    } catch (e) {
      console.warn("Migration notice for item", item._key, e);
    }
  }

  safeCacheItems(allItems);
  applyFilters();
  btn.disabled = false;
  showToast(`Optimization complete: ${migratedCount} photos saved to Firestore and linked!`, "success");
}

async function saveItemEdit(e) {
  e.preventDefault();
  const key = document.getElementById('editItemKey').value;
  if (!key) {
    showToast("Missing item key", "error");
    return;
  }

  const rawEditCategory = document.getElementById('editCategory').value.trim();
  if (rawEditCategory) {
    const resolvedCat = resolveCategoryBeforeSave(rawEditCategory);
    if (resolvedCat === null) {
      document.getElementById('editCategory').focus();
      return;
    }
    document.getElementById('editCategory').value = resolvedCat;
  }

  const saveBtn = document.getElementById('saveChangesBtn');
  const saveText = document.getElementById('saveBtnText');
  saveBtn.disabled = true;
  saveText.textContent = "Saving changes...";

  const rawPrice = document.getElementById('editPrice').value.trim();
  let rawPhoto = document.getElementById('editPhotoUrl').value.trim();

  // If user pasted or kept a raw base64 image, save to Firestore to link clean reference
  if (rawPhoto && (rawPhoto.startsWith('data:image/') || rawPhoto.startsWith('/9j/') || rawPhoto.startsWith('iVBORw0KGgo') || rawPhoto.length > 500)) {
    try {
      saveText.textContent = "Saving photo to Firestore...";
      const firestoreUri = await saveImageToFirestore(rawPhoto, key);
      if (firestoreUri) {
        rawPhoto = firestoreUri;
        document.getElementById('editPhotoUrl').value = firestoreUri;
      }
    } catch (fsErr) {
      console.warn("Firestore upload during save notice:", fsErr);
    }
  }

  const idx = allItems.findIndex((it) => it._key === key);
  const existingItemObj = idx !== -1 ? allItems[idx] : null;
  const origCat = String(existingItemObj?.category ?? editOriginalCategory ?? '').trim();
  const origNumericSku = String(existingItemObj?.numeric_sku ?? editOriginalNumericSku ?? '').trim();

  const cleanEditCat = normalizeCategoryName(document.getElementById('editCategory').value);
  const categoryChanged = rtdbCategoryKeyWeb(origCat) !== rtdbCategoryKeyWeb(cleanEditCat);
  const needsNewNumericSku = shouldReallocateNumericSkuWeb(origNumericSku, origCat, cleanEditCat);

  let editNumericSku = origNumericSku;
  let skuReallocated = false;
  if (needsNewNumericSku) {
    saveText.textContent = "Generating new SKU...";
    const allocated = await allocateNextNumericSkuWeb(cleanEditCat);
    if (allocated) {
      editNumericSku = allocated;
      skuReallocated = Boolean(origNumericSku && allocated !== origNumericSku);
      setEditNumericSkuVisualState('locked', editNumericSku);
    } else if (
      categoryChanged ||
      (origNumericSku.startsWith('000') && rtdbCategoryKeyWeb(cleanEditCat) !== 'UNCATEGORIZED')
    ) {
      showToast("Could not generate new SKU for this category. Check internet connection and try again.", "error");
      saveBtn.disabled = false;
      saveText.textContent = "Save Changes";
      return;
    }
  }

  const existingSkuInput = document.getElementById('editSku').value.trim();
  const syncPrimarySku =
    skuReallocated ||
    shouldSyncPrimarySkuWeb(existingSkuInput, origNumericSku, categoryChanged);
  const finalEditSku = syncPrimarySku && editNumericSku
    ? editNumericSku
    : (existingSkuInput || editNumericSku);
  if (syncPrimarySku && editNumericSku) {
    document.getElementById('editSku').value = editNumericSku;
  }

  const updatedPayload = {
    item_name: document.getElementById('editItemName').value.trim(),
    itemName: document.getElementById('editItemName').value.trim(),
    sku: finalEditSku,
    item_code: finalEditSku,
    itemTag: finalEditSku,
    ...(editNumericSku ? { numeric_sku: editNumericSku } : {}),
    category: cleanEditCat,
    sub_category: document.getElementById('editSubCategory').value.trim(),
    model: document.getElementById('editModel').value.trim(),
    itemModel: document.getElementById('editModel').value.trim(),
    location: document.getElementById('editLocation').value.trim(),
    uom: document.getElementById('editUom').value,
    price: rawPrice,
    itemRetailPrice: parseFloat(rawPrice.replace(/[^0-9.]/g, '')) || 0,
    work_in_price: document.getElementById('editWorkInPrice').value.trim(),
    priority_price: document.getElementById('editPriorityPrice').value.trim(),
    technician_price: document.getElementById('editTechnicianPrice').value.trim(),
    options: document.getElementById('editOptions').value.trim(),
    item_options: document.getElementById('editOptions').value.trim(),
    option_1: document.getElementById('editOptions').value.trim(),
    description: document.getElementById('editDescription').value.trim(),
    itemDescription: document.getElementById('editDescription').value.trim(),
    photo_url: rawPhoto,
    updated_at: Date.now(),
    updated_by: getAuthenticatedUserName(),
    updated_by_uid: getAuthenticatedUserId()
  };

  // 1. Update in local array immediately (preserves live quantity managed via Stock IN/OUT panel)
  if (idx !== -1) {
    allItems[idx] = { ...allItems[idx], ...updatedPayload };
    safeCacheItems(allItems);
  }
  applyFilters();

  const successToastMsg = skuReallocated
    ? `Item updated! SKU: ${origNumericSku} → ${editNumericSku}`
    : (editNumericSku ? `Item updated successfully! (SKU: ${editNumericSku})` : "Item updated successfully!");

  // 2. Sync to Firebase RTDB at active path + '/' + key
  const targetPath = `${window.currentDbPath || 'vijaya_holding/items'}/${key}`;

  const fallbackRestPatch = async () => {
    try {
      const res = await rtdbFetch(`/${targetPath}.json`, {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(updatedPayload)
      });
      if (res.ok) {
        showToast(successToastMsg, "success");
        closeEditModal();
      } else {
        throw new Error(`HTTP ${res.status}`);
      }
    } catch (restErr) {
      showToast("Item updated locally", "info");
      closeEditModal();
    } finally {
      saveBtn.disabled = false;
      saveText.textContent = "Save Changes";
    }
  };

  if (firebaseDb) {
    firebaseDb.ref(targetPath).update(updatedPayload)
      .then(() => {
        showToast(successToastMsg, "success");
        closeEditModal();
        saveBtn.disabled = false;
        saveText.textContent = "Save Changes";
      })
      .catch((err) => {
        console.warn("Firebase SDK update failed, using REST fallback:", err);
        fallbackRestPatch();
      });
  } else {
    fallbackRestPatch();
  }
}

// --------------------------------------------------------------------------
// ITEM DETAIL DRAWER
// --------------------------------------------------------------------------
function openDetailDrawer(itemOrKey) {
  let item = itemOrKey;
  if (typeof itemOrKey === 'string') {
    item = allItems.find((x) => 
      x._key === itemOrKey || 
      String(x.timestamp) === itemOrKey ||
      x.item_key === itemOrKey ||
      x.sku === itemOrKey ||
      x.id === itemOrKey
    );
    if (!item && Array.isArray(computedActivityEvents)) {
      const ev = computedActivityEvents.find(e => e.itemKey === itemOrKey || e.sku === itemOrKey);
      if (ev && ev.item) {
        item = ev.item;
      } else if (ev) {
        item = {
          _key: ev.itemKey,
          item_name: ev.itemName,
          sku: ev.sku,
          quantity: ev.quantity,
          price: ev.price,
          category: ev.category,
          model: ev.model,
          photo_url: ev.photo_url,
          created_by: ev.user,
          created_at: ev.timestamp
        };
      }
    }
  }
  if (!item || typeof item !== 'object') {
    showToast("Item details not found in current catalog", "info");
    return;
  }

  activeDrawerItem = item;
  document.getElementById('drawerItemName').textContent = item.item_name || 'Item Details';
  document.getElementById('drawerSku').textContent = item.numeric_sku || item.sku || item.item_code || '-';
  document.getElementById('drawerQty').textContent = `${item.quantity || item.itemQuantity || 0} ${item.uom || ''}`;
  document.getElementById('drawerPrice').textContent = `Rs. ${item.price || item.itemRetailPrice || 0}`;
  document.getElementById('drawerWorkInPrice').textContent = item.work_in_price ? `Rs. ${item.work_in_price}` : '-';
  document.getElementById('drawerPriorityPrice').textContent = item.priority_price ? `Rs. ${item.priority_price}` : '-';
  document.getElementById('drawerTechPrice').textContent = item.technician_price ? `Rs. ${item.technician_price}` : '-';
  document.getElementById('drawerCategory').textContent = item.category || '-';
  document.getElementById('drawerSubCategory').textContent = item.sub_category || '-';
  document.getElementById('drawerModel').textContent = item.model || '-';
  document.getElementById('drawerLocation').textContent = item.location || '-';
  document.getElementById('drawerOptions').textContent = item.options || item.item_options || item.option_1 || '-';
  document.getElementById('drawerDescription').textContent = item.description || 'No additional notes provided.';

  const img = document.getElementById('drawerImage');
  const placeholder = document.getElementById('drawerImagePlaceholder');
  img.setAttribute('data-photo-url', item.photo_url || '');
  const photoSrc = formatPhotoSrc(item.photo_url);
  if (photoSrc) {
    img.src = photoSrc;
    img.classList.remove('hidden');
    placeholder.classList.add('hidden');
  } else {
    img.src = '';
    img.classList.add('hidden');
    placeholder.classList.remove('hidden');
  }

  const editBtn = document.getElementById('drawerEditBtn');
  const isEditable = Boolean(item._key && allItems.some(x => x._key === item._key));

  if (editBtn) {
    if (isEditable) {
      editBtn.classList.remove('hidden');
      editBtn.onclick = () => {
        closeDetailDrawer();
        openEditModal(item._key);
      };
    } else {
      editBtn.classList.add('hidden');
    }
  }

  renderDrawerStockHistory(item);

  document.getElementById('detailDrawer').classList.remove('hidden');
  lucide.createIcons();
}

function renderDrawerStockHistory(item) {
  const listEl = document.getElementById('drawerStockHistoryList');
  const countEl = document.getElementById('drawerStockHistoryCount');
  if (!listEl) return;

  const targetKey = String(item._key || item.item_key || '').trim();
  const targetSku = String(item.numeric_sku || item.sku || item.item_code || '').trim().toLowerCase();

  // Combine stockLogs and stock events from activityLogs, deduplicating identical timestamps
  const seen = new Set();
  const matched = [];
  const sources = [...(stockLogs || []), ...(activityLogs || [])];

  sources.forEach((log) => {
    if (!log || typeof log !== 'object') return;
    const typeUpper = String(log.type || '').toUpperCase();
    const actUpper = String(log.action || '').toUpperCase();
    const isStockIn = typeUpper === 'STOCK_IN' || actUpper === 'STOCK_ADDED';
    const isStockOut = typeUpper === 'STOCK_OUT' || actUpper === 'STOCK_DEDUCTED';
    if (!isStockIn && !isStockOut) return;

    const logKey = String(log.item_key || '').trim();
    const logSku = String(log.sku || '').trim().toLowerCase();
    const keyMatches = targetKey && logKey && logKey === targetKey;
    const skuMatches = !logKey && targetSku && logSku && logSku === targetSku;
    if (!keyMatches && !skuMatches) return;

    const ts = Number(log.created_at || log.timestamp || 0);
    const qty = Number(log.qty_changed ?? log.quantity ?? 0) || 0;
    const dedupeSig = `${isStockIn ? 'IN' : 'OUT'}|${logKey || logSku}|${qty}|${Math.floor(ts / 2000)}`;
    if (seen.has(dedupeSig)) return;
    seen.add(dedupeSig);

    matched.push({
      isStockIn,
      qty,
      prevQty: log.previous_qty,
      newQty: log.new_qty,
      user: String(log.user_name || log.user || 'Staff').trim() || 'Staff',
      reason: String(log.reason || '').trim(),
      location: String(log.location || '').trim(),
      ts,
    });
  });

  matched.sort((a, b) => b.ts - a.ts);

  if (countEl) countEl.textContent = String(matched.length);

  if (matched.length === 0) {
    listEl.innerHTML = `<p class="text-[11px] text-slate-400 italic py-2">No stock movements recorded yet for this item.</p>`;
    return;
  }

  let html = '';
  matched.slice(0, 30).forEach((ev) => {
    const dtStr = ev.ts > 0
      ? new Date(ev.ts).toLocaleString('en-GB', {
          day: '2-digit',
          month: 'short',
          year: 'numeric',
          hour: '2-digit',
          minute: '2-digit',
          hour12: true,
        })
      : '';
    const hasFlow = ev.prevQty !== undefined && ev.prevQty !== null && ev.newQty !== undefined && ev.newQty !== null;
    const badgeClass = ev.isStockIn
      ? 'bg-emerald-50 text-emerald-800 border-emerald-200'
      : 'bg-red-50 text-red-800 border-red-200';

    html += `
      <div class="rounded-xl border border-slate-200 bg-slate-50/70 p-2.5 space-y-1">
        <div class="flex items-center justify-between gap-2">
          <span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-lg text-[11px] font-bold bg-white text-slate-800 border border-slate-200">
            <i data-lucide="user" class="w-3 h-3 text-blue-600"></i>
            <span>${escapeHtml(ev.user)}</span>
          </span>
          <span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-lg text-xs font-extrabold border ${badgeClass}">
            ${ev.isStockIn ? '+' : '-'}${ev.qty} ${ev.isStockIn ? 'IN' : 'OUT'}
          </span>
        </div>
        <div class="flex items-center justify-between gap-2 text-[11px] text-slate-600">
          <span class="font-semibold">${hasFlow ? `${ev.prevQty} ➔ ${ev.newQty}` : ''}</span>
          <span class="text-[10px] text-slate-400 font-mono">${escapeHtml(dtStr)}</span>
        </div>
        ${(ev.reason || ev.location) ? `
          <div class="flex items-center gap-1.5 flex-wrap text-[11px] text-slate-600 pt-0.5">
            ${ev.reason ? `<span>${escapeHtml(ev.reason)}</span>` : ''}
            ${ev.location ? `<span class="px-1.5 py-0.5 rounded bg-indigo-50 text-indigo-700 border border-indigo-200 text-[10px] font-semibold">${escapeHtml(ev.location)}</span>` : ''}
          </div>
        ` : ''}
      </div>
    `;
  });

  listEl.innerHTML = html;
}

function closeDetailDrawer() {
  document.getElementById('detailDrawer').classList.add('hidden');
  activeDrawerItem = null;
}

// --------------------------------------------------------------------------
// LIGHTBOX
// --------------------------------------------------------------------------
function openLightbox(urlOrKey) {
  if (!urlOrKey) return;
  let url = urlOrKey;
  if (urlOrKey.length < 100) {
    const item = allItems.find((x) => x._key === urlOrKey);
    if (item && item.photo_url) url = item.photo_url;
  }
  const lbImg = document.getElementById('lightboxImage');
  lbImg.setAttribute('data-photo-url', url || '');
  const photoSrc = formatPhotoSrc(url);
  if (photoSrc) {
    lbImg.src = photoSrc;
  } else {
    if (!url || !url.startsWith('firestore://')) return;
    lbImg.src = '';
  }
  document.getElementById('lightboxModal').classList.remove('hidden');
  lucide.createIcons();
}

function closeLightbox() {
  document.getElementById('lightboxModal').classList.add('hidden');
}

// --------------------------------------------------------------------------
// CSV EXPORT
// --------------------------------------------------------------------------
function exportCSV() {
  if (filteredItems.length === 0) {
    showToast("No data to export", "info");
    return;
  }

  const headers = ["SKU", "Item Name", "Category", "Sub Category", "Model", "Quantity", "UOM", "Retail Price", "Work-In Price", "Priority Price", "Technician Price", "Location", "Options", "Description"];
  const rows = filteredItems.map((it) => [
    `"${(it.numeric_sku || it.sku || it.item_code || '').replace(/"/g, '""')}"`,
    `"${(it.item_name || '').replace(/"/g, '""')}"`,
    `"${(it.category || '').replace(/"/g, '""')}"`,
    `"${(it.sub_category || '').replace(/"/g, '""')}"`,
    `"${(it.model || '').replace(/"/g, '""')}"`,
    `"${it.quantity || it.itemQuantity || 0}"`,
    `"${(it.uom || '').replace(/"/g, '""')}"`,
    `"${(it.price || it.itemRetailPrice || 0)}"`,
    `"${(it.work_in_price || '')}"`,
    `"${(it.priority_price || '')}"`,
    `"${(it.technician_price || '')}"`,
    `"${(it.location || '').replace(/"/g, '""')}"`,
    `"${(it.options || it.item_options || it.option_1 || '').replace(/"/g, '""')}"`,
    `"${(it.description || '').replace(/"/g, '""')}"`
  ]);

  const csvContent = "data:text/csv;charset=utf-8," + [headers.join(','), ...rows.map(r => r.join(','))].join('\n');
  const encodedUri = encodeURI(csvContent);
  const link = document.createElement("a");
  link.setAttribute("href", encodedUri);
  link.setAttribute("download", `wijaya_holding_inventory_${new Date().toISOString().slice(0, 10)}.csv`);
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  showToast("CSV exported successfully", "success");
}

// --------------------------------------------------------------------------
// TOAST UTILITY
// --------------------------------------------------------------------------
function showToast(message, type = 'info') {
  const container = document.getElementById('toastContainer');
  const toast = document.createElement('div');
  toast.className = "toast-animate flex items-center gap-2.5 px-4 py-2.5 rounded-xl shadow-lg border text-xs font-medium pointer-events-auto bg-white text-slate-800";

  let icon = 'info';
  if (type === 'success') {
    toast.classList.add('border-emerald-200');
    icon = 'check-circle';
    toast.innerHTML = `<i data-lucide="${icon}" class="w-4 h-4 text-emerald-600"></i><span>${escapeHtml(message)}</span>`;
  } else if (type === 'error') {
    toast.classList.add('border-red-200');
    icon = 'alert-triangle';
    toast.innerHTML = `<i data-lucide="${icon}" class="w-4 h-4 text-red-600"></i><span>${escapeHtml(message)}</span>`;
  } else {
    toast.classList.add('border-blue-200');
    toast.innerHTML = `<i data-lucide="${icon}" class="w-4 h-4 text-blue-600"></i><span>${escapeHtml(message)}</span>`;
  }

  container.appendChild(toast);
  lucide.createIcons();

  setTimeout(() => {
    toast.style.opacity = '0';
    toast.style.transition = 'opacity 0.3s ease';
    setTimeout(() => toast.remove(), 300);
  }, 3500);
}

// --------------------------------------------------------------------------
// TAB NAVIGATION: CATALOG VS DAILY LOG VS QT UPDATE
// --------------------------------------------------------------------------
function switchMainTab(tab) {
  if (tab === 'users' && !isCurrentUserAdmin()) {
    showToast("Permission denied: Only Administrators can manage users.", "error");
    tab = 'catalog';
  }
  currentMainTab = tab;
  const catalogView = document.getElementById('catalogTabContent');
  const activityView = document.getElementById('activityTabContent');
  const qtUpdateView = document.getElementById('qtUpdateTabContent');
  const usersView = document.getElementById('usersTabContent');

  // Desktop tabs
  const navCatalog = document.getElementById('navTabCatalog');
  const navActivity = document.getElementById('navTabActivity');
  const navQtUpdate = document.getElementById('navTabQtUpdate');
  const navUsers = document.getElementById('navTabUsers');

  // Mobile tabs
  const mobCatalog = document.getElementById('mobileNavTabCatalog');
  const mobActivity = document.getElementById('mobileNavTabActivity');
  const mobQtUpdate = document.getElementById('mobileNavTabQtUpdate');
  const mobUsers = document.getElementById('mobileNavTabUsers');

  // Hide all tabs first
  if (catalogView) catalogView.classList.add('hidden');
  if (activityView) activityView.classList.add('hidden');
  if (qtUpdateView) qtUpdateView.classList.add('hidden');
  if (usersView) usersView.classList.add('hidden');

  // Reset desktop tab styles
  const defaultDesktopClass = "flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-semibold text-slate-600 hover:text-slate-900 transition-all cursor-pointer";
  if (navCatalog) navCatalog.className = defaultDesktopClass;
  if (navActivity) navActivity.className = defaultDesktopClass;
  if (navQtUpdate) navQtUpdate.className = defaultDesktopClass;
  if (navUsers) {
    navUsers.className = isCurrentUserAdmin() ? defaultDesktopClass : `${defaultDesktopClass} hidden`;
  }

  // Reset mobile tab styles
  const defaultMobileClass = "flex-1 flex items-center justify-center gap-1.5 py-2 px-2 rounded-xl text-xs font-semibold text-slate-600 bg-slate-50 border border-slate-200 shrink-0";
  if (mobCatalog) mobCatalog.className = defaultMobileClass;
  if (mobActivity) mobActivity.className = defaultMobileClass;
  if (mobQtUpdate) mobQtUpdate.className = defaultMobileClass;
  if (mobUsers) {
    mobUsers.className = isCurrentUserAdmin() ? defaultMobileClass : `${defaultMobileClass} hidden`;
  }

  if (tab === 'activity') {
    if (activityView) activityView.classList.remove('hidden');
    if (navActivity) navActivity.className = "flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-semibold bg-white text-emerald-700 shadow-xs transition-all cursor-pointer";
    if (mobActivity) mobActivity.className = "flex-1 flex items-center justify-center gap-1.5 py-2 px-2 rounded-xl text-xs font-semibold bg-emerald-50 text-emerald-700 border border-emerald-200 shrink-0";
    computeActivityData();
    renderActivityView();
  } else if (tab === 'qtUpdate') {
    if (qtUpdateView) qtUpdateView.classList.remove('hidden');
    if (navQtUpdate) navQtUpdate.className = "flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-semibold bg-white text-indigo-700 shadow-xs transition-all cursor-pointer";
    if (mobQtUpdate) mobQtUpdate.className = "flex-1 flex items-center justify-center gap-1.5 py-2 px-2 rounded-xl text-xs font-semibold bg-indigo-50 text-indigo-700 border border-indigo-200 shrink-0";
    renderQtUpdateItems();
  } else if (tab === 'users') {
    if (usersView) usersView.classList.remove('hidden');
    if (navUsers) navUsers.className = "flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-semibold bg-white text-purple-700 shadow-xs transition-all cursor-pointer";
    if (mobUsers) mobUsers.className = "flex-1 flex items-center justify-center gap-1.5 py-2 px-2 rounded-xl text-xs font-semibold bg-purple-50 text-purple-700 border border-purple-200 shrink-0";
    attachUsersListener();
    renderUsersTable();
  } else {
    if (catalogView) catalogView.classList.remove('hidden');
    if (navCatalog) navCatalog.className = "flex items-center gap-2 px-3 py-1.5 rounded-lg text-xs font-semibold bg-white text-blue-700 shadow-xs transition-all cursor-pointer";
    if (mobCatalog) mobCatalog.className = "flex-1 flex items-center justify-center gap-1.5 py-2 px-2 rounded-xl text-xs font-semibold bg-blue-50 text-blue-700 border border-blue-200 shrink-0";
  }
  lucide.createIcons();
}

// --------------------------------------------------------------------------
// QT UPDATE & MULTI-LOCATION STOCK MANAGER
// --------------------------------------------------------------------------
let qtSearchQuery = '';
const qtExpandedItemKeys = new Set();
const qtItemDraftLocations = {}; // key -> [{ location: string, quantity: number }]

function handleQtUpdateSearch(val) {
  qtSearchQuery = (val || '').trim().toLowerCase();
  const clearBtn = document.getElementById('qtUpdateClearSearch');
  if (clearBtn) {
    if (qtSearchQuery) {
      clearBtn.classList.remove('hidden');
    } else {
      clearBtn.classList.add('hidden');
    }
  }
  renderQtUpdateItems();
}

function clearQtUpdateSearch() {
  const input = document.getElementById('qtUpdateSearchInput');
  if (input) input.value = '';
  qtSearchQuery = '';
  const clearBtn = document.getElementById('qtUpdateClearSearch');
  if (clearBtn) clearBtn.classList.add('hidden');
  renderQtUpdateItems();
}

function getItemLocationsList(item) {
  // 1. If stock_locations map exists
  if (item.stock_locations && typeof item.stock_locations === 'object' && !Array.isArray(item.stock_locations)) {
    const list = [];
    Object.entries(item.stock_locations).forEach(([loc, q]) => {
      if (loc && loc.trim()) {
        list.push({ location: loc.trim(), quantity: parseFloat(q) || 0 });
      }
    });
    if (list.length > 0) return list;
  }

  // 2. If location field has comma-separated syntax like "Rack A (70), Rack B (30)" or "Rack A: 70 | Rack B: 30"
  const rawLoc = (item.location || '').toString().trim();
  const totalQty = parseFloat(item.quantity || item.itemQuantity || 0) || 0;
  if (rawLoc.includes('(') || rawLoc.includes(':')) {
    const parts = rawLoc.split(/[,|]/);
    const parsed = [];
    for (const p of parts) {
      const matchParen = p.match(/(.*?)\s*\(([\d.]+)\)/);
      const matchColon = p.match(/(.*?)\s*:\s*([\d.]+)/);
      if (matchParen) {
        parsed.push({ location: matchParen[1].trim(), quantity: parseFloat(matchParen[2]) || 0 });
      } else if (matchColon) {
        parsed.push({ location: matchColon[1].trim(), quantity: parseFloat(matchColon[2]) || 0 });
      }
    }
    if (parsed.length > 0) return parsed;
  }

  // 3. Single default location
  return [{
    location: rawLoc || 'Main Store',
    quantity: totalQty
  }];
}

function toggleQtLocationsPanel(itemKey) {
  if (qtExpandedItemKeys.has(itemKey)) {
    qtExpandedItemKeys.delete(itemKey);
  } else {
    qtExpandedItemKeys.add(itemKey);
    // Initialize draft for this item if not present
    const item = allItems.find(it => (it._key || it.timestamp || '').toString() === itemKey);
    if (item) {
      qtItemDraftLocations[itemKey] = JSON.parse(JSON.stringify(getItemLocationsList(item)));
    }
  }
  renderQtUpdateItems();
}

function addQtLocationRow(itemKey) {
  if (!qtItemDraftLocations[itemKey]) {
    const item = allItems.find(it => (it._key || it.timestamp || '').toString() === itemKey);
    qtItemDraftLocations[itemKey] = item ? JSON.parse(JSON.stringify(getItemLocationsList(item))) : [];
  }
  qtItemDraftLocations[itemKey].push({ location: '', quantity: 0 });
  renderQtUpdateItems();
}

function removeQtLocationRow(itemKey, index) {
  if (qtItemDraftLocations[itemKey] && qtItemDraftLocations[itemKey].length > 1) {
    qtItemDraftLocations[itemKey].splice(index, 1);
    renderQtUpdateItems();
  } else {
    showToast("At least one location entry is required", "warning");
  }
}

function updateQtDraftField(itemKey, index, field, value) {
  if (qtItemDraftLocations[itemKey] && qtItemDraftLocations[itemKey][index]) {
    if (field === 'quantity') {
      qtItemDraftLocations[itemKey][index].quantity = parseFloat(value) || 0;
    } else {
      qtItemDraftLocations[itemKey][index].location = value;
    }
    
    const item = allItems.find(it => (it._key || it.timestamp || '').toString() === itemKey);
    const originalQty = item ? getItemQtyNumber(item) : 0;
    const currentSum = qtItemDraftLocations[itemKey].reduce((sum, r) => sum + (parseFloat(r.quantity) || 0), 0);
    
    const totalEl = document.getElementById(`qtDraftTotal_${itemKey}`);
    if (totalEl) {
      totalEl.textContent = currentSum;
    }

    const warnEl = document.getElementById(`qtDraftWarning_${itemKey}`);
    const saveBtn = document.getElementById(`qtSaveBtn_${itemKey}`);
    if (warnEl) {
      const diff = Math.round((originalQty - currentSum) * 100) / 100;
      if (diff === 0) {
        warnEl.innerHTML = `<span class="text-emerald-600 font-semibold flex items-center gap-1"><i data-lucide="check-circle" class="w-3.5 h-3.5"></i> Total matches original stock (${originalQty})</span>`;
        if (saveBtn) {
          saveBtn.disabled = false;
          saveBtn.classList.remove('opacity-50', 'cursor-not-allowed');
        }
      } else if (diff > 0) {
        warnEl.innerHTML = `<span class="text-amber-600 font-semibold flex items-center gap-1"><i data-lucide="alert-triangle" class="w-3.5 h-3.5"></i> Needs ${diff} more to match original total (${originalQty})</span>`;
        if (saveBtn) {
          saveBtn.disabled = true;
          saveBtn.classList.add('opacity-50', 'cursor-not-allowed');
        }
      } else {
        warnEl.innerHTML = `<span class="text-rose-600 font-semibold flex items-center gap-1"><i data-lucide="alert-circle" class="w-3.5 h-3.5"></i> Exceeds original total by ${Math.abs(diff)} (Original: ${originalQty})</span>`;
        if (saveBtn) {
          saveBtn.disabled = true;
          saveBtn.classList.add('opacity-50', 'cursor-not-allowed');
        }
      }
      lucide.createIcons();
    }
  }
}

async function saveQtLocations(itemKey) {
  const rows = qtItemDraftLocations[itemKey];
  if (!rows || rows.length === 0) {
    showToast("No location entries to save", "warning");
    return;
  }

  const itemIdx = allItems.findIndex(it => (it._key || it.timestamp || '').toString() === itemKey);
  if (itemIdx === -1) {
    showToast("Item not found", "error");
    return;
  }

  const item = allItems[itemIdx];
  const originalTotalQty = getItemQtyNumber(item);

  // Clean & validate rows
  const validRows = [];
  let totalQty = 0;
  for (const r of rows) {
    const loc = (r.location || '').trim();
    const q = parseFloat(r.quantity) || 0;
    if (!loc) {
      showToast("Please enter a location name for each row", "warning");
      return;
    }
    validRows.push({ location: loc, quantity: q });
    totalQty += q;
  }

  // Check that total quantity remains unchanged
  const diff = Math.round((totalQty - originalTotalQty) * 100) / 100;
  if (diff !== 0) {
    showToast(`Quantity must match original total of ${originalTotalQty}! (Current sum: ${totalQty})`, "error");
    return;
  }

  // Format location string & stock_locations map
  let summaryLocationStr = "";
  const stockLocationsMap = {};
  validRows.forEach((r, idx) => {
    stockLocationsMap[r.location] = r.quantity;
    if (validRows.length === 1) {
      summaryLocationStr = r.location;
    } else {
      summaryLocationStr += (idx > 0 ? ", " : "") + `${r.location} (${r.quantity})`;
    }
  });

  const updatedPayload = {
    quantity: originalTotalQty.toString(),
    itemQuantity: originalTotalQty,
    location: summaryLocationStr,
    stock_locations: stockLocationsMap,
    updated_at: Date.now(),
    updated_by: getAuthenticatedUserName(),
    updated_by_uid: getAuthenticatedUserId()
  };

  // 1. Update in local array immediately
  allItems[itemIdx] = {
    ...allItems[itemIdx],
    ...updatedPayload
  };
  safeCacheItems(allItems);
  applyFilters();

  // Close expanded panel
  qtExpandedItemKeys.delete(itemKey);
  delete qtItemDraftLocations[itemKey];
  renderQtUpdateItems();

  showToast(`Saved locations! Total stock remains ${originalTotalQty} across ${validRows.length} location(s)`, "success");

  // 2. Sync to Firebase Realtime Database
  const targetPath = `${window.currentDbPath || 'vijaya_holding/items'}/${itemKey}`;
  try {
    if (firebaseDb) {
      await firebaseDb.ref(targetPath).update(updatedPayload);
    } else {
      await rtdbFetch(`/${targetPath}.json`, {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(updatedPayload)
      });
    }
  } catch (e) {
    console.warn("Background Firebase sync notice:", e);
  }
}

function renderQtUpdateItems() {
  const container = document.getElementById('qtUpdateItemList');
  const countEl = document.getElementById('qtResultsCount');
  if (!container) return;

  // 1. If user hasn't searched yet, show initial friendly search prompt (do not show items)
  if (!qtSearchQuery) {
    if (countEl) countEl.textContent = '0';
    container.innerHTML = `
      <div class="text-center py-12 sm:py-16 px-4 text-slate-400">
        <div class="w-14 h-14 sm:w-16 sm:h-16 mx-auto mb-3.5 rounded-2xl bg-indigo-50/80 border border-indigo-100/80 flex items-center justify-center text-indigo-500 shadow-xs">
          <i data-lucide="search" class="w-7 h-7 sm:w-8 sm:h-8"></i>
        </div>
        <h4 class="text-sm sm:text-base font-bold text-slate-700">Search for an item to update locations</h4>
        <p class="text-xs text-slate-400 max-w-md mx-auto mt-1.5">
          Type an item name, SKU, or model in the search box above to view and manage its warehouse locations and quantities.
        </p>
      </div>
    `;
    lucide.createIcons();
    return;
  }

  let items = [...allItems];
  items = items.filter(it => {
    const name = String(it.item_name || '').toLowerCase();
    const sku = String(it.sku || it.item_code || '').toLowerCase();
    const category = String(it.category || '').toLowerCase();
    const model = String(it.model || '').toLowerCase();
    const loc = String(it.location || '').toLowerCase();
    return name.includes(qtSearchQuery) ||
           sku.includes(qtSearchQuery) ||
           category.includes(qtSearchQuery) ||
           model.includes(qtSearchQuery) ||
           loc.includes(qtSearchQuery);
  });

  if (countEl) countEl.textContent = items.length;

  if (items.length === 0) {
    container.innerHTML = `
      <div class="text-center py-12 px-4 text-slate-400">
        <div class="w-12 h-12 mx-auto mb-3 rounded-full bg-slate-100 flex items-center justify-center text-slate-400">
          <i data-lucide="search-x" class="w-6 h-6"></i>
        </div>
        <p class="text-sm font-semibold text-slate-600">No items match your search</p>
        <p class="text-xs text-slate-400 mt-1">Try searching by a different name, SKU, or clear the search query.</p>
      </div>
    `;
    lucide.createIcons();
    return;
  }

  // Display up to 50 items for super fast rendering
  const displayItems = items.slice(0, 50);

  container.innerHTML = displayItems.map(item => {
    const key = (item._key || item.timestamp || '').toString();
    const sku = item.sku || item.item_code || 'NO-SKU';
    const name = item.item_name || 'Unnamed Item';
    const currentQty = getItemQtyNumber(item);
    const currentLoc = item.location || 'Not Specified';
    const uom = item.uom || 'units';
    const isExpanded = qtExpandedItemKeys.has(key);

    const currentLocationsList = qtItemDraftLocations[key] || getItemLocationsList(item);
    const draftTotal = currentLocationsList.reduce((sum, r) => sum + (parseFloat(r.quantity) || 0), 0);

    const photo = item.photo_url || '';
    const photoSrc = formatPhotoSrc(photo);
    let imageHtml = '';
    if (photoSrc || (photo && (photo.startsWith('rtdb://') || photo.startsWith('firestore://')))) {
      imageHtml = `
        <div class="w-12 h-12 rounded-lg overflow-hidden bg-slate-100 border border-slate-200 shrink-0 cursor-zoom-in relative flex items-center justify-center" onclick="event.stopPropagation(); openLightbox('${escapeHtml(key)}')">
          <img src="${escapeHtml(photoSrc)}" data-photo-url="${escapeHtml(photo)}" alt="Thumbnail" class="w-full h-full object-cover ${photoSrc ? '' : 'hidden'}" onerror="this.style.display='none'; if(this.nextElementSibling) this.nextElementSibling.classList.remove('hidden');" />
          <div class="${photoSrc ? 'hidden' : ''} placeholder-avatar w-full h-full flex items-center justify-center text-slate-300 absolute inset-0"><i data-lucide="package" class="w-5 h-5"></i></div>
        </div>`;
    } else {
      imageHtml = `
        <div class="w-12 h-12 rounded-lg bg-slate-100 border border-slate-200 flex items-center justify-center text-slate-400 shrink-0">
          <i data-lucide="package" class="w-5 h-5"></i>
        </div>`;
    }

    return `
      <div class="border border-slate-200 rounded-xl bg-white overflow-hidden transition-all shadow-2xs hover:border-slate-300">
        <!-- Item Main Row -->
        <div class="p-3 sm:p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 sm:gap-4">
          <div class="flex items-start gap-3 min-w-0">
            ${imageHtml}
            <div class="min-w-0 flex-1">
              <div class="flex items-center gap-2 flex-wrap">
                <h4 class="text-xs sm:text-sm font-semibold text-slate-900 truncate">${escapeHtml(name)}</h4>
                ${item.model ? `<span class="text-[10px] sm:text-[11px] text-slate-500 bg-slate-100 px-1.5 py-0.5 rounded">${escapeHtml(item.model)}</span>` : ''}
              </div>
              <div class="flex items-center gap-2 sm:gap-3 text-xs text-slate-500 mt-1 flex-wrap">
                <span class="flex items-center gap-1 font-medium text-slate-700">
                  <i data-lucide="boxes" class="w-3.5 h-3.5 text-slate-400"></i>
                  Total Qty: <strong class="text-slate-900">${currentQty}</strong> ${escapeHtml(uom)}
                </span>
                <span class="flex items-center gap-1 text-slate-600">
                  <i data-lucide="map-pin" class="w-3.5 h-3.5 text-indigo-500"></i>
                  <span class="truncate max-w-[200px] sm:max-w-xs md:max-w-md">${escapeHtml(currentLoc)}</span>
                </span>
              </div>
            </div>
          </div>

          <!-- Action Button: Locations (hidden when panel is open) -->
          ${!isExpanded ? `
            <div class="flex items-center gap-2 shrink-0 self-end sm:self-center">
              <button
                type="button"
                onclick="toggleQtLocationsPanel('${escapeHtml(key)}')"
                class="flex items-center gap-1.5 px-3 py-1.5 sm:px-3.5 sm:py-2 rounded-lg text-xs font-semibold bg-indigo-50 text-indigo-700 hover:bg-indigo-100 border border-indigo-200 transition-all cursor-pointer"
              >
                <i data-lucide="map-pin" class="w-3.5 h-3.5"></i>
                <span>Locations</span>
                ${currentLocationsList.length > 1 ? `<span class="px-1.5 py-0.2 rounded text-[10px] bg-indigo-200 text-indigo-800">${currentLocationsList.length}</span>` : ''}
              </button>
            </div>
          ` : ''}
        </div>

        <!-- Locations Multi-Location Expandable Panel -->
        ${isExpanded ? `
          <div class="bg-slate-50 border-t border-slate-200 p-3 sm:p-5 space-y-3 sm:space-y-4">
            <div class="flex items-center justify-between flex-wrap gap-2">
              <div id="qtDraftWarning_${key}" class="text-[11px]">
                ${Math.round((currentQty - draftTotal) * 100) / 100 === 0
                  ? `<span class="text-emerald-600 font-semibold flex items-center gap-1"><i data-lucide="check-circle" class="w-3.5 h-3.5"></i> Total matches original stock (${currentQty})</span>`
                  : `<span class="text-amber-600 font-semibold flex items-center gap-1"><i data-lucide="alert-triangle" class="w-3.5 h-3.5"></i> Must sum to original stock: ${currentQty} ${escapeHtml(uom)}</span>`}
              </div>
              <div class="flex items-center gap-2 sm:gap-3">
                <span class="text-xs text-slate-600">
                  Sum: <strong id="qtDraftTotal_${key}" class="text-indigo-700 font-bold text-sm">${draftTotal}</strong> / <span class="font-bold text-slate-800">${currentQty}</span> ${escapeHtml(uom)}
                </span>
                <button
                  type="button"
                  onclick="addQtLocationRow('${escapeHtml(key)}')"
                  class="flex items-center gap-1 px-2.5 py-1 sm:px-3 sm:py-1.5 rounded-lg text-xs font-semibold bg-emerald-600 hover:bg-emerald-700 text-white shadow-2xs transition-colors cursor-pointer"
                  title="Add another location for this item"
                >
                  <i data-lucide="plus" class="w-3.5 h-3.5"></i>
                  <span>Add Location</span>
                </button>
              </div>
            </div>

            <!-- Location Rows Table / Form -->
            <div class="space-y-2">
              ${currentLocationsList.map((row, idx) => `
                <div class="flex items-center gap-2 sm:gap-3 bg-white p-2 sm:p-3 rounded-xl border border-slate-200 shadow-2xs">
                  <div class="w-5 sm:w-6 text-center text-xs font-bold text-slate-400">#${idx + 1}</div>
                  
                  <!-- Location Input -->
                  <div class="flex-1 min-w-0">
                    <label class="block text-[10px] font-semibold uppercase text-slate-400 mb-0.5">Location / Shelf</label>
                    <div class="relative">
                      <i data-lucide="map-pin" class="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-1/2 -translate-y-1/2"></i>
                      <input
                        type="text"
                        value="${escapeHtml(row.location || '')}"
                        oninput="updateQtDraftField('${escapeHtml(key)}', ${idx}, 'location', this.value)"
                        placeholder="e.g. Rack A-1, Bin 4, Workshop"
                        class="w-full pl-8 pr-2.5 sm:pr-3 py-1.5 bg-slate-50 border border-slate-200 rounded-lg text-xs font-medium focus:bg-white focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-600"
                      />
                    </div>
                  </div>

                  <!-- Quantity Input -->
                  <div class="w-24 sm:w-32 md:w-36">
                    <label class="block text-[10px] font-semibold uppercase text-slate-400 mb-0.5">Quantity</label>
                    <input
                      type="number"
                      step="any"
                      value="${row.quantity !== undefined ? row.quantity : 0}"
                      oninput="updateQtDraftField('${escapeHtml(key)}', ${idx}, 'quantity', this.value)"
                      placeholder="0"
                      class="w-full px-2.5 sm:px-3 py-1.5 bg-slate-50 border border-slate-200 rounded-lg text-xs font-bold text-slate-900 focus:bg-white focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-600"
                    />
                  </div>

                  <!-- Remove Button -->
                  <div class="pt-3.5">
                    <button
                      type="button"
                      onclick="removeQtLocationRow('${escapeHtml(key)}', ${idx})"
                      class="p-1.5 text-slate-400 hover:text-rose-600 hover:bg-rose-50 rounded-lg transition-colors cursor-pointer"
                      title="Remove this location"
                    >
                      <i data-lucide="trash-2" class="w-4 h-4"></i>
                    </button>
                  </div>
                </div>
              `).join('')}
            </div>

            <!-- Save & Cancel Buttons -->
            <div class="flex items-center justify-end gap-2 pt-2 border-t border-slate-200">
              <button
                type="button"
                onclick="toggleQtLocationsPanel('${escapeHtml(key)}')"
                class="px-3 py-1.5 rounded-lg text-xs font-medium text-slate-600 hover:bg-slate-200/60 transition-colors cursor-pointer"
              >
                Cancel
              </button>
              <button
                id="qtSaveBtn_${key}"
                type="button"
                onclick="saveQtLocations('${escapeHtml(key)}')"
                ${Math.round((currentQty - draftTotal) * 100) / 100 !== 0 ? 'disabled' : ''}
                class="flex items-center gap-1.5 px-4 py-1.5 rounded-lg text-xs font-bold bg-indigo-600 hover:bg-indigo-700 text-white shadow-xs transition-colors cursor-pointer ${Math.round((currentQty - draftTotal) * 100) / 100 !== 0 ? 'opacity-50 cursor-not-allowed' : ''}"
              >
                <i data-lucide="check" class="w-3.5 h-3.5"></i>
                <span>Save Locations</span>
              </button>
            </div>

          </div>
        ` : ''}
      </div>
    `;
  }).join('');

  if (items.length > 50) {
    container.innerHTML += `
      <div class="text-center py-3 text-xs text-slate-500">
        Showing first 50 results of ${items.length} matching items. Refine your search above to find specific items.
      </div>
    `;
  }

  lucide.createIcons();
}

// --------------------------------------------------------------------------
// DATE UTILITIES FOR DAILY ACTIVITY LOGS
// --------------------------------------------------------------------------
function parseItemTimestamp(raw) {
  if (!raw) return null;
  let val = Number(raw);
  if (isNaN(val) || val <= 0) {
    const parsed = Date.parse(raw);
    if (!isNaN(parsed)) return new Date(parsed);
    return null;
  }
  if (val < 10000000000) {
    val *= 1000;
  }
  return new Date(val);
}

function toDateKey(dateObj) {
  if (!dateObj || isNaN(dateObj.getTime())) return null;
  const y = dateObj.getFullYear();
  const m = String(dateObj.getMonth() + 1).padStart(2, '0');
  const d = String(dateObj.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function formatDisplayDate(dateKey) {
  if (!dateKey) return 'Unknown Date';
  try {
    const parts = dateKey.split('-');
    if (parts.length !== 3) return dateKey;
    const y = parseInt(parts[0], 10);
    const m = parseInt(parts[1], 10) - 1;
    const d = parseInt(parts[2], 10);
    const dt = new Date(y, m, d);
    return dt.toLocaleDateString(undefined, { weekday: 'short', year: 'numeric', month: 'short', day: 'numeric' });
  } catch (_) {
    return dateKey;
  }
}

function getRelativeDateLabel(dateKey) {
  const todayKey = toDateKey(new Date());
  const yesterday = new Date();
  yesterday.setDate(yesterday.getDate() - 1);
  const yesterdayKey = toDateKey(yesterday);

  if (dateKey === todayKey) return 'Today';
  if (dateKey === yesterdayKey) return 'Yesterday';
  return null;
}

// --------------------------------------------------------------------------
// ACTIVITY DATA AGGREGATION ENGINE
// --------------------------------------------------------------------------
function computeActivityData() {
  const events = [];
  const seenEventIds = new Set();

  // 1. Process all items from catalog (Added & Modified)
  allItems.forEach((it) => {
    const key = it._key || it.timestamp;
    const cDt = parseItemTimestamp(it.created_at || it.timestamp);
    const uDt = parseItemTimestamp(it.updated_at);
    const sku = String(it.sku || it.item_code || it.itemTag || '').trim();
    const itemName = String(it.item_name || it.itemName || 'Unnamed Item').trim();
    const category = String(it.category || 'General').trim();
    const model = String(it.model || '').trim();
    const qty = it.quantity || it.itemQuantity || 0;
    const price = it.price || it.itemRetailPrice || 0;
    const photo = it.photo_url || '';
    const creator = String(it.created_by || it.createdBy || 'Admin').trim();
    const modifier = String(it.updated_by || creator || 'Admin').trim();

    // Check if soft deleted in item record
    const isSoftDeleted = it.is_deleted === true || it.deleted === true || it.status === 'deleted';
    if (isSoftDeleted) {
      const dDt = parseItemTimestamp(it.deleted_at || it.updated_at || it.timestamp) || new Date();
      const dKey = toDateKey(dDt);
      const delEventId = `del_${key}`;
      if (!seenEventIds.has(delEventId)) {
        seenEventIds.add(delEventId);
        events.push({
          id: delEventId,
          action: 'DELETED',
          itemKey: key,
          sku: sku,
          itemName: itemName,
          category: category,
          model: model,
          quantity: qty,
          price: price,
          photo_url: photo,
          timestamp: dDt.getTime(),
          dateKey: dKey,
          timeStr: dDt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
          user: it.deleted_by || modifier || 'Admin',
          item: it
        });
      }
    }

    // Creation / Added event
    if (cDt) {
      const cKey = toDateKey(cDt);
      const addEventId = `add_${key}`;
      if (!seenEventIds.has(addEventId)) {
        seenEventIds.add(addEventId);
        events.push({
          id: addEventId,
          action: 'ADDED',
          itemKey: key,
          sku: sku,
          itemName: itemName,
          category: category,
          model: model,
          quantity: qty,
          price: price,
          photo_url: photo,
          timestamp: cDt.getTime(),
          dateKey: cKey,
          timeStr: cDt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
          user: creator,
          item: it
        });
      }
    }

    // Modification event (if updated_at differs from creation by > 5 mins)
    if (uDt && cDt) {
      const diffSec = Math.abs((uDt.getTime() - cDt.getTime()) / 1000);
      const uKey = toDateKey(uDt);
      const cKey = toDateKey(cDt);
      if (diffSec > 300 || uKey !== cKey) {
        const modEventId = `mod_${key}_${uDt.getTime()}`;
        if (!seenEventIds.has(modEventId)) {
          seenEventIds.add(modEventId);
          events.push({
            id: modEventId,
            action: 'MODIFIED',
            itemKey: key,
            sku: sku,
            itemName: itemName,
            category: category,
            model: model,
            quantity: qty,
            price: price,
            photo_url: photo,
            timestamp: uDt.getTime(),
            dateKey: uKey,
            timeStr: uDt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
            user: modifier,
            item: it
          });
        }
      }
    }
  });

  // Build quick lookup map by itemKey to enrich log rows with photo/price/SKU
  const itemsByKey = {};
  allItems.forEach((it) => {
    const k = String(it._key || it.timestamp || '').trim();
    if (k) itemsByKey[k] = it;
  });

  function normalizeLogAction(rawAction, rawType) {
    const act = String(rawAction || '').toUpperCase().trim();
    const typ = String(rawType || '').toUpperCase().trim();
    if (act === 'STOCK_ADDED' || act === 'STOCK_IN' || typ === 'STOCK_IN') {
      return 'STOCK_IN';
    }
    if (act === 'STOCK_DEDUCTED' || act === 'STOCK_OUT' || typ === 'STOCK_OUT') {
      return 'STOCK_OUT';
    }
    return act || 'DELETED';
  }

  // 2. Process explicit stock_logs & activity_logs from RTDB (deduplicated)
  const combinedLogs = [
    ...stockLogs.map(l => ({ ...l, _source: 'stock_logs' })),
    ...activityLogs.map(l => ({ ...l, _source: 'activity_logs' })),
  ];
  const seenStockSignatures = new Set();

  combinedLogs.forEach((log) => {
    const key = log._key || log.item_key || `log_${Math.random()}`;
    const action = normalizeLogAction(log.action, log.type);
    const lDt = parseItemTimestamp(log.timestamp || log.created_at) || new Date();
    const lKey = toDateKey(lDt);
    const tsMs = lDt.getTime();
    const itemKey = String(log.item_key || key).trim();
    const linkedItem = itemsByKey[itemKey] || null;

    const hasPrev = log.previous_qty !== undefined && log.previous_qty !== null && log.previous_qty !== '';
    const hasNew = log.new_qty !== undefined && log.new_qty !== null && log.new_qty !== '';
    const prevQty = hasPrev ? Number(log.previous_qty) : null;
    const newQty = hasNew ? Number(log.new_qty) : null;
    const rawQtyChanged = log.qty_changed !== undefined && log.qty_changed !== null && log.qty_changed !== ''
      ? Math.abs(Number(log.qty_changed))
      : (hasPrev && hasNew ? Math.abs(newQty - prevQty) : Math.abs(Number(log.quantity || 0)));
    const qtyChanged = isNaN(rawQtyChanged) ? 0 : rawQtyChanged;

    const isStockMove = action === 'STOCK_IN' || action === 'STOCK_OUT';
    if (isStockMove) {
      // Deduplicate movements recorded in both stock_logs and activity_logs
      const sig = `${itemKey}|${action}|${Math.floor(tsMs / 1000)}|${qtyChanged}|${prevQty ?? ''}|${newQty ?? ''}`;
      if (seenStockSignatures.has(sig)) return;
      seenStockSignatures.add(sig);
    }

    const eventId = `${log._source}_${key}`;
    if (!seenEventIds.has(eventId)) {
      seenEventIds.add(eventId);
      const user = String(log.user_name || log.user || 'Admin').trim() || 'Admin';
      events.push({
        id: eventId,
        action: action,
        itemKey: itemKey,
        sku: String(log.sku || (linkedItem ? (linkedItem.numeric_sku || linkedItem.sku || linkedItem.item_code || '') : '')).trim(),
        itemName: String(log.item_name || (linkedItem ? (linkedItem.item_name || linkedItem.itemName || 'Item') : 'Item')).trim(),
        category: String(log.category || (linkedItem ? (linkedItem.category || 'General') : 'General')).trim(),
        model: String(log.model || (linkedItem ? (linkedItem.model || '') : '')).trim(),
        quantity: isStockMove ? qtyChanged : (log.quantity || 0),
        qtyChanged: qtyChanged,
        previousQty: prevQty,
        newQty: newQty,
        reason: String(log.reason || '').trim(),
        location: String(log.location || '').trim(),
        details: String(log.details || '').trim(),
        price: log.price || (linkedItem ? (linkedItem.price || linkedItem.itemRetailPrice || 0) : 0),
        photo_url: log.photo_url || (linkedItem ? (linkedItem.photo_url || '') : ''),
        timestamp: tsMs,
        dateKey: lKey,
        timeStr: lDt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
        user: user,
        item: linkedItem
      });
    }
  });

  // 2B. Include initial Stock IN for items created with qty > 0 that didn't
  // write an explicit New Item stock log (e.g., items created via Web Dashboard).
  const explicitStockByItem = {};
  events.forEach((ev) => {
    if (ev.action === 'STOCK_IN' || ev.action === 'STOCK_OUT') {
      const k = String(ev.itemKey || '').trim();
      if (!k) return;
      if (!explicitStockByItem[k]) explicitStockByItem[k] = [];
      explicitStockByItem[k].push(ev);
    }
  });

  allItems.forEach((it) => {
    const key = String(it._key || it.timestamp || '').trim();
    if (!key) return;
    const cDt = parseItemTimestamp(it.created_at || it.timestamp);
    if (!cDt) return;

    const itemStockEvs = explicitStockByItem[key] || [];
    const hasInitialLog = itemStockEvs.some(
      (ev) =>
        ev.action === 'STOCK_IN' &&
        (ev.previousQty === 0 || (ev.reason && ev.reason.toLowerCase().includes('new item')))
    );
    if (hasInitialLog) return;

    let initialQty = 0;
    if (itemStockEvs.length > 0) {
      const earliest = [...itemStockEvs].sort((a, b) => a.timestamp - b.timestamp)[0];
      if (earliest.previousQty !== null && earliest.previousQty !== undefined && earliest.previousQty > 0) {
        initialQty = Number(earliest.previousQty) || 0;
      }
    } else {
      const rawQ = it.quantity !== undefined && it.quantity !== null && String(it.quantity).trim() !== ''
        ? it.quantity
        : (it.itemQuantity ?? 0);
      initialQty = parseFloat(rawQ) || 0;
    }

    if (initialQty > 0) {
      const initId = `init_stock_in_${key}`;
      if (!seenEventIds.has(initId)) {
        seenEventIds.add(initId);
        const cKey = toDateKey(cDt);
        const creator = String(it.created_by || it.createdBy || 'Admin').trim() || 'Admin';
        events.push({
          id: initId,
          action: 'STOCK_IN',
          itemKey: key,
          sku: String(it.numeric_sku || it.sku || it.item_code || it.itemTag || '').trim(),
          itemName: String(it.item_name || it.itemName || 'Unnamed Item').trim(),
          category: String(it.category || 'General').trim(),
          model: String(it.model || '').trim(),
          quantity: initialQty,
          qtyChanged: initialQty,
          previousQty: 0,
          newQty: initialQty,
          reason: 'New Item Initial Stock',
          location: String(it.location || '').trim(),
          details: `Initial stock: 0 ➔ ${initialQty} (+${initialQty} units) by ${creator}`,
          price: it.price || it.itemRetailPrice || 0,
          photo_url: it.photo_url || '',
          timestamp: cDt.getTime(),
          dateKey: cKey,
          timeStr: cDt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' }),
          user: creator,
          item: it
        });
      }
    }
  });

  // Sort all events descending by timestamp (newest first)
  events.sort((a, b) => b.timestamp - a.timestamp);
  computedActivityEvents = events;

  // 3. Build Daily Activity Groups
  const groupMap = {};
  events.forEach((ev) => {
    const dKey = ev.dateKey;
    if (!dKey) return;
    if (!groupMap[dKey]) {
      groupMap[dKey] = {
        dateKey: dKey,
        displayDate: formatDisplayDate(dKey),
        relativeLabel: getRelativeDateLabel(dKey),
        addedCount: 0,
        modifiedCount: 0,
        deletedCount: 0,
        stockInCount: 0,
        stockInQty: 0,
        stockOutCount: 0,
        stockOutQty: 0,
        stockInUsers: {},
        stockOutUsers: {},
        categories: {},
        users: {}
      };
    }

    const grp = groupMap[dKey];
    const uName = ev.user || 'Admin';

    if (ev.action === 'ADDED') grp.addedCount++;
    else if (ev.action === 'MODIFIED') grp.modifiedCount++;
    else if (ev.action === 'DELETED') grp.deletedCount++;
    else if (ev.action === 'STOCK_IN') {
      const q = Number(ev.qtyChanged || ev.quantity || 0) || 0;
      grp.stockInCount++;
      grp.stockInQty += q;
      grp.stockInUsers[uName] = (grp.stockInUsers[uName] || 0) + q;
    } else if (ev.action === 'STOCK_OUT') {
      const q = Number(ev.qtyChanged || ev.quantity || 0) || 0;
      grp.stockOutCount++;
      grp.stockOutQty += q;
      grp.stockOutUsers[uName] = (grp.stockOutUsers[uName] || 0) + q;
    }

    if (ev.category) {
      grp.categories[ev.category] = (grp.categories[ev.category] || 0) + 1;
    }
    if (uName) {
      grp.users[uName] = (grp.users[uName] || 0) + 1;
    }
  });

  // Sort daily groups descending by dateKey (newest dates first)
  dailyActivityGroups = Object.values(groupMap).sort((a, b) => b.dateKey.localeCompare(a.dateKey));

  // 4. Update Header and Banner Badges
  const todayKey = toDateKey(new Date());
  const todayGrp = groupMap[todayKey];
  const todayAdded = todayGrp ? todayGrp.addedCount : 0;

  const navTodayBadge = document.getElementById('navTodayBadge');
  if (navTodayBadge) navTodayBadge.textContent = `+${todayAdded} Today`;

  const mobileNavTodayBadge = document.getElementById('mobileNavTodayBadge');
  if (mobileNavTodayBadge) mobileNavTodayBadge.textContent = `+${todayAdded}`;

  const bannerTodayLabel = document.getElementById('bannerTodayScansLabel');
  if (bannerTodayLabel) bannerTodayLabel.textContent = `Today: +${todayAdded} Scanned`;

  const navCatalog = document.getElementById('navCatalogCount');
  if (navCatalog) navCatalog.textContent = (totalDbCount || allItems.length).toLocaleString();

  const mobileNavCatalog = document.getElementById('mobileNavCatalogCount');
  if (mobileNavCatalog) mobileNavCatalog.textContent = (totalDbCount || allItems.length).toLocaleString();

  applyActivityFilters();
}

// --------------------------------------------------------------------------
// ACTIVITY FILTERING & SEARCH
// --------------------------------------------------------------------------
function applyActivityFilters() {
  const todayKey = toDateKey(new Date());
  const yesterday = new Date();
  yesterday.setDate(yesterday.getDate() - 1);
  const yesterdayKey = toDateKey(yesterday);

  const d7 = new Date();
  d7.setDate(d7.getDate() - 7);
  const d7Key = toDateKey(d7);

  const d30 = new Date();
  d30.setDate(d30.getDate() - 30);
  const d30Key = toDateKey(d30);

  filteredActivityEvents = computedActivityEvents.filter((ev) => {
    // 1. Date Range Filter
    if (selectedActivityRange === 'TODAY') {
      if (ev.dateKey !== todayKey) return false;
    } else if (selectedActivityRange === 'YESTERDAY') {
      if (ev.dateKey !== yesterdayKey) return false;
    } else if (selectedActivityRange === '7DAYS') {
      if (ev.dateKey < d7Key) return false;
    } else if (selectedActivityRange === '30DAYS') {
      if (ev.dateKey < d30Key) return false;
    } else if (selectedActivityRange !== 'ALL') {
      // Specific date selected (e.g., '2026-11-20')
      if (ev.dateKey !== selectedActivityRange) return false;
    }

    // 2. Action Filter
    if (selectedActivityAction !== 'ALL') {
      if (ev.action !== selectedActivityAction) return false;
    }

    // 3. Search Query
    if (activitySearchQuery) {
      const q = activitySearchQuery.toLowerCase();
      const matchSku = (ev.sku || '').toLowerCase().includes(q);
      const matchName = (ev.itemName || '').toLowerCase().includes(q);
      const matchCat = (ev.category || '').toLowerCase().includes(q);
      const matchUser = (ev.user || '').toLowerCase().includes(q);
      const matchReason = (ev.reason || '').toLowerCase().includes(q);
      const matchLoc = (ev.location || '').toLowerCase().includes(q);
      const matchDetails = (ev.details || '').toLowerCase().includes(q);
      if (!matchSku && !matchName && !matchCat && !matchUser && !matchReason && !matchLoc && !matchDetails) return false;
    }

    return true;
  });

  activityCurrentPage = 1;
  stockMovementsLimit = 50;
}

function setActivityRange(range) {
  selectedActivityRange = range;
  const customPicker = document.getElementById('activityCustomDatePicker');
  if (customPicker && !['TODAY', 'YESTERDAY', '7DAYS', '30DAYS', 'ALL'].includes(range)) {
    customPicker.value = range;
  } else if (customPicker && range === 'ALL') {
    customPicker.value = '';
  }

  // Update button styling
  const buttons = [
    { id: 'rangeBtnAll', active: range === 'ALL' },
    { id: 'rangeBtnToday', active: range === 'TODAY' },
    { id: 'rangeBtnYesterday', active: range === 'YESTERDAY' },
    { id: 'rangeBtn7Days', active: range === '7DAYS' },
    { id: 'rangeBtn30Days', active: range === '30DAYS' }
  ];

  buttons.forEach(b => {
    const el = document.getElementById(b.id);
    if (el) {
      if (b.active) {
        el.className = "px-2.5 py-1.5 rounded-lg text-xs font-semibold transition-all shrink-0 bg-blue-600 text-white shadow-xs cursor-pointer";
      } else {
        el.className = "px-2.5 py-1.5 rounded-lg text-xs font-semibold transition-all shrink-0 bg-slate-100 hover:bg-slate-200 text-slate-700 cursor-pointer";
      }
    }
  });

  const resetBtn = document.getElementById('resetDateFilterBtn');
  if (resetBtn) {
    if (range !== 'ALL') resetBtn.classList.remove('hidden');
    else resetBtn.classList.add('hidden');
  }

  applyActivityFilters();
  renderActivityView();
}

function handleActivityDatePick(val) {
  if (!val) {
    setActivityRange('ALL');
    return;
  }
  setActivityRange(val);
}

function toggleActivityFilterPanel() {
  const panel = document.getElementById('activityFilterSection');
  const btn = document.getElementById('toggleActivityFilterBtn');
  if (!panel) return;
  const isHidden = panel.classList.contains('hidden');
  if (isHidden) {
    panel.classList.remove('hidden');
    if (btn) {
      btn.classList.add('bg-blue-50', 'text-blue-700', 'border-blue-300', 'shadow-sm');
      btn.classList.remove('bg-white', 'text-slate-600');
    }
  } else {
    panel.classList.add('hidden');
    if (btn) {
      btn.classList.remove('bg-blue-50', 'text-blue-700', 'border-blue-300', 'shadow-sm');
      btn.classList.add('bg-white', 'text-slate-600');
    }
  }
  lucide.createIcons();
}

function updateStockMovementsFilterButtons() {
  const allBtn = document.getElementById('stockMovementsFilter_ALL');
  const inBtn = document.getElementById('stockMovementsFilter_STOCK_IN');
  const outBtn = document.getElementById('stockMovementsFilter_STOCK_OUT');

  const isIn = stockMovementsFilter === 'STOCK_IN';
  const isOut = stockMovementsFilter === 'STOCK_OUT';
  const isAll = !isIn && !isOut;

  if (allBtn) {
    allBtn.className = isAll
      ? "px-2.5 py-1 rounded-lg text-xs font-bold bg-blue-600 text-white shadow-2xs transition-all cursor-pointer"
      : "px-2.5 py-1 rounded-lg text-xs font-bold text-slate-600 hover:text-slate-900 transition-all cursor-pointer";
  }
  if (inBtn) {
    inBtn.className = isIn
      ? "px-2.5 py-1 rounded-lg text-xs font-bold bg-emerald-600 text-white shadow-2xs transition-all cursor-pointer flex items-center gap-1"
      : "px-2.5 py-1 rounded-lg text-xs font-bold text-slate-600 hover:text-emerald-700 transition-all cursor-pointer flex items-center gap-1";
  }
  if (outBtn) {
    outBtn.className = isOut
      ? "px-2.5 py-1 rounded-lg text-xs font-bold bg-amber-600 text-white shadow-2xs transition-all cursor-pointer flex items-center gap-1"
      : "px-2.5 py-1 rounded-lg text-xs font-bold text-slate-600 hover:text-amber-700 transition-all cursor-pointer flex items-center gap-1";
  }
}

function setStockMovementsFilter(mode) {
  stockMovementsFilter = mode;
  stockMovementsLimit = 50;
  updateStockMovementsFilterButtons();
  renderStockMovementsTable();
  lucide.createIcons();
}

function resetAllActivityFilters() {
  const datePicker = document.getElementById('activityCustomDatePicker');
  if (datePicker) datePicker.value = '';
  const actionFilter = document.getElementById('activityActionFilter');
  if (actionFilter) actionFilter.value = 'ALL';
  const searchInput = document.getElementById('activitySearchInput');
  if (searchInput) searchInput.value = '';
  const clearBtn = document.getElementById('clearActivitySearchBtn');
  if (clearBtn) clearBtn.classList.add('hidden');
  activitySearchQuery = '';
  selectedActivityAction = 'ALL';
  stockMovementsFilter = 'ALL';
  updateStockMovementsFilterButtons();
  setActivityRange('ALL');
}

function filterActivityToDate(dateStr) {
  setActivityRange(dateStr);
  openDateItemsModal(dateStr);
}

function handleActivityActionFilter(action) {
  selectedActivityAction = action;
  applyActivityFilters();
  renderActivityView();
}

function handleActivitySearch(val) {
  activitySearchQuery = val.trim();
  const clearBtn = document.getElementById('clearActivitySearchBtn');
  if (clearBtn) {
    if (activitySearchQuery) clearBtn.classList.remove('hidden');
    else clearBtn.classList.add('hidden');
  }
  applyActivityFilters();
  renderActivityView();
}

function clearActivitySearch() {
  const input = document.getElementById('activitySearchInput');
  if (input) input.value = '';
  activitySearchQuery = '';
  const clearBtn = document.getElementById('clearActivitySearchBtn');
  if (clearBtn) clearBtn.classList.add('hidden');
  applyActivityFilters();
  renderActivityView();
}

// --------------------------------------------------------------------------
// RENDER ACTIVITY VIEW: KPIS, BREAKDOWN TABLE, STOCK MOVEMENTS DETAILS
// --------------------------------------------------------------------------
function renderActivityView() {
  updateStockMovementsFilterButtons();
  renderActivityKpis();
  renderDailyBreakdownTable();
  renderStockMovementsTable();
  lucide.createIcons();
}

// State for Date Items Popup Modal
let currentDateModalKey = null;
let dateModalActionFilter = 'ALL';
let dateModalSearchQuery = '';

function openDateItemsModal(dateKey) {
  currentDateModalKey = dateKey;
  dateModalActionFilter = selectedActivityAction || 'ALL';
  dateModalSearchQuery = activitySearchQuery || '';

  const searchInput = document.getElementById('dateItemsSearchInput');
  if (searchInput) searchInput.value = dateModalSearchQuery;
  const clearSearchBtn = document.getElementById('clearDateItemsSearchBtn');
  if (clearSearchBtn) {
    if (dateModalSearchQuery) clearSearchBtn.classList.remove('hidden');
    else clearSearchBtn.classList.add('hidden');
  }

  const modal = document.getElementById('dateItemsModal');
  const titleEl = document.getElementById('dateItemsModalTitle');
  if (!modal) return;

  const group = dailyActivityGroups.find(g => g.dateKey === dateKey);
  const displayDate = group ? group.displayDate : dateKey;
  if (titleEl) titleEl.textContent = `Activity Items — ${displayDate}`;

  updateDateModalActionButtons();
  renderDateModalItems();

  modal.classList.remove('hidden');
  document.body.classList.add('overflow-hidden');
  lucide.createIcons();
}

function closeDateItemsModal() {
  const modal = document.getElementById('dateItemsModal');
  if (modal) modal.classList.add('hidden');
  document.body.classList.remove('overflow-hidden');
  currentDateModalKey = null;
}

function setDateModalActionFilter(action) {
  dateModalActionFilter = action;
  updateDateModalActionButtons();
  renderDateModalItems();
  lucide.createIcons();
}

function updateDateModalActionButtons() {
  const actions = ['ALL', 'STOCK_IN', 'STOCK_OUT', 'ADDED', 'MODIFIED', 'DELETED'];
  actions.forEach(act => {
    const btn = document.getElementById(`modalActionBtn_${act}`);
    if (!btn) return;
    if (dateModalActionFilter === act) {
      if (act === 'STOCK_IN') {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-emerald-600 text-white shadow-2xs cursor-pointer transition-colors";
      } else if (act === 'STOCK_OUT') {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-amber-600 text-white shadow-2xs cursor-pointer transition-colors";
      } else {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-blue-600 text-white shadow-2xs cursor-pointer transition-colors";
      }
    } else {
      if (act === 'STOCK_IN') {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-white hover:bg-emerald-50 text-emerald-700 border border-emerald-200 cursor-pointer transition-colors";
      } else if (act === 'STOCK_OUT') {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-white hover:bg-amber-50 text-amber-800 border border-amber-200 cursor-pointer transition-colors";
      } else {
        btn.className = "px-2.5 py-1 rounded-lg text-xs font-semibold bg-white hover:bg-slate-100 text-slate-600 border border-slate-200 cursor-pointer transition-colors";
      }
    }
  });
}

function handleDateItemsModalSearch(val) {
  dateModalSearchQuery = val.trim();
  const clearBtn = document.getElementById('clearDateItemsSearchBtn');
  if (clearBtn) {
    if (dateModalSearchQuery) clearBtn.classList.remove('hidden');
    else clearBtn.classList.add('hidden');
  }
  renderDateModalItems();
  lucide.createIcons();
}

function clearDateItemsModalSearch() {
  dateModalSearchQuery = '';
  const input = document.getElementById('dateItemsSearchInput');
  if (input) input.value = '';
  const clearBtn = document.getElementById('clearDateItemsSearchBtn');
  if (clearBtn) clearBtn.classList.add('hidden');
  renderDateModalItems();
  lucide.createIcons();
}

function renderDateModalItems() {
  const tbody = document.getElementById('dateItemsModalTableBody');
  const subEl = document.getElementById('dateItemsModalSubtitle');
  const countEl = document.getElementById('dateItemsModalCount');
  if (!tbody || !currentDateModalKey) return;

  const allDateEvents = computedActivityEvents.filter(ev => ev.dateKey === currentDateModalKey);
  let filtered = allDateEvents;

  if (dateModalActionFilter !== 'ALL') {
    filtered = filtered.filter(ev => ev.action === dateModalActionFilter);
  }

  if (dateModalSearchQuery) {
    const q = dateModalSearchQuery.toLowerCase();
    filtered = filtered.filter(ev =>
      (ev.sku && ev.sku.toLowerCase().includes(q)) ||
      (ev.itemName && ev.itemName.toLowerCase().includes(q)) ||
      (ev.category && ev.category.toLowerCase().includes(q)) ||
      (ev.model && ev.model.toLowerCase().includes(q)) ||
      (ev.user && ev.user.toLowerCase().includes(q)) ||
      (ev.reason && ev.reason.toLowerCase().includes(q)) ||
      (ev.location && ev.location.toLowerCase().includes(q)) ||
      (ev.details && ev.details.toLowerCase().includes(q))
    );
  }

  if (subEl) {
    let totalIn = 0;
    let totalOut = 0;
    filtered.forEach(ev => {
      if (ev.action === 'STOCK_IN') totalIn += (Number(ev.qtyChanged || ev.quantity) || 0);
      else if (ev.action === 'STOCK_OUT') totalOut += (Number(ev.qtyChanged || ev.quantity) || 0);
    });
    const stockSummary = (totalIn > 0 || totalOut > 0)
      ? ` • Stock IN: +${totalIn.toLocaleString()} | Stock OUT: -${totalOut.toLocaleString()}`
      : '';
    subEl.textContent = `${filtered.length} of ${allDateEvents.length} events recorded on this date${stockSummary}`;
  }
  if (countEl) countEl.textContent = `${filtered.length} event${filtered.length === 1 ? '' : 's'}`;

  if (filtered.length === 0) {
    tbody.innerHTML = `<tr><td colspan="8" class="text-center py-8 text-slate-400 font-medium">No matching item activity found</td></tr>`;
    return;
  }

  let html = '';
  filtered.forEach(ev => {
    let actionBadge = '';
    if (ev.action === 'STOCK_IN' || ev.action === 'STOCK_ADDED') {
      actionBadge = '<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-800 border border-emerald-200">+ Stock IN</span>';
    } else if (ev.action === 'STOCK_OUT' || ev.action === 'STOCK_DEDUCTED') {
      actionBadge = '<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-amber-100 text-amber-800 border border-amber-200">- Stock OUT</span>';
    } else if (ev.action === 'ADDED') {
      actionBadge = '<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-teal-100 text-teal-800 border border-teal-200">Added</span>';
    } else if (ev.action === 'MODIFIED') {
      actionBadge = '<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-blue-100 text-blue-800 border border-blue-200">Updated</span>';
    } else if (ev.action === 'DELETED') {
      actionBadge = '<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-red-100 text-red-800 border border-red-200">Removed</span>';
    } else {
      actionBadge = `<span class="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold bg-slate-100 text-slate-800 border border-slate-200">${escapeHtml(ev.action)}</span>`;
    }

    const priceNum = Number(ev.price);
    const priceFormatted = (!isNaN(priceNum) && priceNum > 0)
      ? 'Rs. ' + priceNum.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
      : (ev.price ? `Rs. ${ev.price}` : '-');

    const photoSrc = formatPhotoSrc(ev.photo_url);
    const photoHtml = photoSrc
      ? `<img src="${photoSrc}" alt="${escapeHtml(ev.itemName)}" class="w-8 h-8 rounded-lg object-cover bg-slate-100 border border-slate-200 shrink-0 cursor-pointer" onclick="openLightbox('${photoSrc}')" />`
      : `<div class="w-8 h-8 rounded-lg bg-slate-100 border border-slate-200 flex items-center justify-center text-slate-400 shrink-0"><i data-lucide="package" class="w-3.5 h-3.5"></i></div>`;

    const safeKey = escapeHtml(ev.itemKey || '').replace(/'/g, "\\'");

    // Quantity cell: highlight +qty / -qty and prev -> new for Stock IN / OUT
    let qtyCellHtml = `<span class="font-bold text-slate-800">${escapeHtml(String(ev.quantity ?? '-'))}</span>`;
    if (ev.action === 'STOCK_IN' || ev.action === 'STOCK_OUT') {
      const isIn = ev.action === 'STOCK_IN';
      const qVal = Number(ev.qtyChanged || ev.quantity || 0) || 0;
      const hasFlow = ev.previousQty !== null && ev.previousQty !== undefined && ev.newQty !== null && ev.newQty !== undefined;
      qtyCellHtml = `
        <div class="inline-flex flex-col items-center">
          <span class="font-extrabold ${isIn ? 'text-emerald-700' : 'text-amber-700'}">
            ${isIn ? '+' : '-'}${qVal.toLocaleString()}
          </span>
          ${hasFlow ? `<span class="text-[10px] text-slate-400 font-medium">${ev.previousQty} ➔ ${ev.newQty}</span>` : ''}
        </div>
      `;
    }

    const metaParts = [];
    if (ev.reason) metaParts.push(escapeHtml(ev.reason));
    if (ev.location) metaParts.push(`Loc: ${escapeHtml(ev.location)}`);
    const metaSubHtml = metaParts.length > 0
      ? `<div class="text-[10px] text-slate-500 mt-0.5 truncate max-w-[240px]">${metaParts.join(' • ')}</div>`
      : '';

    html += `
      <tr class="hover:bg-slate-50 transition-colors">
        <td class="py-2.5 px-4 font-mono text-[11px] text-slate-500 whitespace-nowrap">
          ${escapeHtml(ev.timeStr || '--:--')}
        </td>
        <td class="py-2.5 px-3 whitespace-nowrap">
          ${actionBadge}
        </td>
        <td class="py-2.5 px-4">
          <div class="flex items-center gap-2.5">
            ${photoHtml}
            <div class="min-w-0">
              <div class="font-bold text-slate-900 truncate max-w-[200px] hover:text-blue-600 cursor-pointer" onclick="openDetailDrawer('${safeKey}')">
                ${escapeHtml(ev.itemName || 'Unnamed Item')}
              </div>
              <div class="text-[10px] font-mono text-slate-500 truncate max-w-[160px]">
                SKU: ${escapeHtml(ev.sku || '-')}
              </div>
              ${metaSubHtml}
            </div>
          </div>
        </td>
        <td class="py-2.5 px-3 hidden md:table-cell text-slate-600">
          <div>${escapeHtml(ev.category || '-')}</div>
          <div class="text-[10px] text-slate-400">${escapeHtml(ev.model || '-')}</div>
        </td>
        <td class="py-2.5 px-3 text-center whitespace-nowrap">
          ${qtyCellHtml}
        </td>
        <td class="py-2.5 px-3 text-right font-semibold text-slate-900 whitespace-nowrap">
          ${priceFormatted}
        </td>
        <td class="py-2.5 px-3 hidden sm:table-cell text-slate-700 font-medium whitespace-nowrap">
          ${escapeHtml(ev.user || 'Admin')}
        </td>
        <td class="py-2.5 px-3 text-right whitespace-nowrap">
          <button
            onclick="openDetailDrawer('${safeKey}')"
            class="p-1.5 text-slate-400 hover:text-blue-600 hover:bg-blue-50 rounded-lg transition-colors cursor-pointer"
            title="View Item Details"
          >
            <i data-lucide="eye" class="w-3.5 h-3.5"></i>
          </button>
        </td>
      </tr>
    `;
  });
  tbody.innerHTML = html;
}

function renderActivityKpis() {
  let added = 0;
  let modified = 0;
  let deleted = 0;
  let stockInUnits = 0;
  let stockOutUnits = 0;
  const activeDates = new Set();

  filteredActivityEvents.forEach(ev => {
    if (ev.dateKey) activeDates.add(ev.dateKey);
    if (ev.action === 'ADDED') added++;
    else if (ev.action === 'MODIFIED') modified++;
    else if (ev.action === 'DELETED') deleted++;
    else if (ev.action === 'STOCK_IN') stockInUnits += (Number(ev.qtyChanged || ev.quantity) || 0);
    else if (ev.action === 'STOCK_OUT') stockOutUnits += (Number(ev.qtyChanged || ev.quantity) || 0);
  });

  const elAdded = document.getElementById('activityStatAdded');
  const elMod = document.getElementById('activityStatModified');
  const elDel = document.getElementById('activityStatDeleted');
  const elDays = document.getElementById('activityStatDays');

  if (elAdded) elAdded.textContent = added.toLocaleString();
  if (elMod) elMod.textContent = modified.toLocaleString();
  if (elDel) elDel.textContent = deleted.toLocaleString();
  if (elDays) elDays.textContent = activeDates.size.toLocaleString();

  const todayKey = toDateKey(new Date());
  const todayGroup = dailyActivityGroups.find(g => g.dateKey === todayKey);
  const todayAddedCount = todayGroup ? todayGroup.addedCount : 0;
  const trendEl = document.getElementById('activityStatAddedTrend');
  if (trendEl) {
    trendEl.textContent = `+${todayAddedCount} new today • IN +${stockInUnits.toLocaleString()} / OUT -${stockOutUnits.toLocaleString()}`;
  }
}

function formatDailyUserSummary(grp) {
  const names = Object.entries(grp.users || {})
    .sort((a, b) => b[1] - a[1])
    .slice(0, 3)
    .map(([name]) => escapeHtml(name))
    .join(', ');
  return names || '-';
}

function renderDailyBreakdownTable() {
  const tbody = document.getElementById('dailyBreakdownTableBody');
  const tfoot = document.getElementById('dailyBreakdownTableFoot');
  const countEl = document.getElementById('dailyBreakdownCount');
  if (!tbody) return;

  // Build displayed date groups directly from filteredActivityEvents so every
  // row's counts, categories, users, and TOTAL CHANGES match the View Items popup 100%.
  const filteredGroupMap = {};
  filteredActivityEvents.forEach((ev) => {
    const dKey = ev.dateKey;
    if (!dKey) return;
    if (!filteredGroupMap[dKey]) {
      filteredGroupMap[dKey] = {
        dateKey: dKey,
        displayDate: formatDisplayDate(dKey),
        relativeLabel: getRelativeDateLabel(dKey),
        addedCount: 0,
        modifiedCount: 0,
        deletedCount: 0,
        stockInCount: 0,
        stockOutCount: 0,
        totalCount: 0,
        categories: {},
        users: {}
      };
    }

    const grp = filteredGroupMap[dKey];
    grp.totalCount++;

    if (ev.action === 'ADDED') grp.addedCount++;
    else if (ev.action === 'MODIFIED') grp.modifiedCount++;
    else if (ev.action === 'DELETED') grp.deletedCount++;
    else if (ev.action === 'STOCK_IN') grp.stockInCount++;
    else if (ev.action === 'STOCK_OUT') grp.stockOutCount++;

    if (ev.category) {
      grp.categories[ev.category] = (grp.categories[ev.category] || 0) + 1;
    }
    const uName = (ev.user || '').trim() || 'Admin';
    grp.users[uName] = (grp.users[uName] || 0) + 1;
  });

  const displayedGroups = Object.values(filteredGroupMap).sort((a, b) =>
    b.dateKey.localeCompare(a.dateKey)
  );

  if (displayedGroups.length === 0) {
    const actionLabel = selectedActivityAction === 'STOCK_IN'
      ? 'Stock IN'
      : (selectedActivityAction === 'STOCK_OUT' ? 'Stock OUT' : selectedActivityAction.toLowerCase());
    let dateMsg = 'No activity dates recorded yet';
    if (selectedActivityRange !== 'ALL' && selectedActivityAction !== 'ALL') {
      dateMsg = `No ${actionLabel} activity recorded for ${escapeHtml(selectedActivityRange)}`;
    } else if (selectedActivityRange !== 'ALL') {
      dateMsg = `No activity recorded for ${escapeHtml(selectedActivityRange)}`;
    } else if (selectedActivityAction !== 'ALL') {
      dateMsg = `No ${actionLabel} activity recorded`;
    } else if (activitySearchQuery) {
      dateMsg = `No activity dates found matching "${escapeHtml(activitySearchQuery)}"`;
    }
    tbody.innerHTML = `<tr><td colspan="8" class="text-center py-8 text-slate-400 font-medium">${dateMsg}</td></tr>`;
    if (tfoot) tfoot.innerHTML = '';
    if (countEl) countEl.textContent = '0';
    return;
  }

  if (countEl) countEl.textContent = displayedGroups.length.toString();

  let totalAdded = 0;
  let totalModified = 0;
  let totalDeleted = 0;
  let totalChangesAll = 0;

  let html = '';
  displayedGroups.forEach((grp) => {
    totalAdded += grp.addedCount;
    totalModified += grp.modifiedCount;
    totalDeleted += grp.deletedCount;
    totalChangesAll += grp.totalCount;

    const isToday = grp.relativeLabel === 'Today';
    const isYesterday = grp.relativeLabel === 'Yesterday';
    const isSelected = selectedActivityRange === grp.dateKey;

    // Top 2 categories from the filtered events on this date
    const catEntries = Object.entries(grp.categories || {}).sort((a, b) => b[1] - a[1]).slice(0, 2);
    const catStr = catEntries.map(e => `${escapeHtml(e[0])} (${e[1]})`).join(', ') || '-';

    const userSummaryHtml = formatDailyUserSummary(grp);

    const stockSubParts = [];
    if (grp.stockInCount > 0) stockSubParts.push(`${grp.stockInCount} IN`);
    if (grp.stockOutCount > 0) stockSubParts.push(`${grp.stockOutCount} OUT`);
    const totalSubHtml = stockSubParts.length > 0
      ? `<div class="text-[10px] text-slate-500 font-medium mt-0.5">${stockSubParts.join(' • ')}</div>`
      : '';

    html += `
      <tr class="hover:bg-slate-50/80 transition-colors ${isSelected ? 'bg-blue-50/50' : ''}">
        <td class="py-3 px-4 sm:px-6 whitespace-nowrap">
          <div class="flex items-center gap-2">
            <span class="font-bold text-slate-900">${escapeHtml(grp.displayDate)}</span>
            ${isToday ? '<span class="text-[10px] font-bold px-2 py-0.5 rounded-full bg-emerald-100 text-emerald-800">Today</span>' : ''}
            ${isYesterday ? '<span class="text-[10px] font-bold px-2 py-0.5 rounded-full bg-blue-100 text-blue-800">Yesterday</span>' : ''}
          </div>
        </td>
        <td class="py-3 px-4 text-center">
          <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-bold ${grp.addedCount > 0 ? 'bg-emerald-50 text-emerald-700 border border-emerald-200' : 'text-slate-400 bg-slate-50'}">
            +${grp.addedCount}
          </span>
        </td>
        <td class="py-3 px-4 text-center">
          <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-bold ${grp.modifiedCount > 0 ? 'bg-blue-50 text-blue-700 border border-blue-200' : 'text-slate-400 bg-slate-50'}">
            ${grp.modifiedCount}
          </span>
        </td>
        <td class="py-3 px-4 text-center">
          <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-bold ${grp.deletedCount > 0 ? 'bg-red-50 text-red-700 border border-red-200' : 'text-slate-400 bg-slate-50'}">
            ${grp.deletedCount}
          </span>
        </td>
        <td class="py-3 px-4 text-center">
          <div class="inline-flex flex-col items-center">
            <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-extrabold bg-slate-100 text-slate-800 border border-slate-200">
              ${grp.totalCount.toLocaleString()}
            </span>
            ${totalSubHtml}
          </div>
        </td>
        <td class="py-3 px-4 hidden md:table-cell text-slate-600 truncate max-w-[180px]">
          ${catStr}
        </td>
        <td class="py-3 px-4 hidden sm:table-cell text-slate-600 max-w-[240px]">
          <div class="text-xs leading-snug">${userSummaryHtml}</div>
        </td>
        <td class="py-3 px-4 text-right whitespace-nowrap">
          <button
            onclick="openDateItemsModal('${grp.dateKey}')"
            class="px-2.5 py-1 text-xs font-semibold text-blue-600 hover:text-blue-800 bg-blue-50 hover:bg-blue-100 rounded-lg transition-colors cursor-pointer"
            title="View items activity popup"
          >
            View Items →
          </button>
        </td>
      </tr>
    `;
  });

  tbody.innerHTML = html;

  if (tfoot) {
    const footerLabel = selectedActivityRange !== 'ALL'
      ? `Total for Selected Date`
      : `Total Across ${displayedGroups.length} Dates`;
    tfoot.innerHTML = `
      <tr>
        <td class="py-3 px-4 sm:px-6">${footerLabel}</td>
        <td class="py-3 px-4 text-center text-emerald-700">+${totalAdded.toLocaleString()}</td>
        <td class="py-3 px-4 text-center text-blue-700">${totalModified.toLocaleString()}</td>
        <td class="py-3 px-4 text-center text-red-700">${totalDeleted.toLocaleString()}</td>
        <td class="py-3 px-4 text-center font-extrabold text-slate-900">${totalChangesAll.toLocaleString()}</td>
        <td class="py-3 px-4 hidden md:table-cell">-</td>
        <td class="py-3 px-4 hidden sm:table-cell">-</td>
        <td class="py-3 px-4 text-right text-slate-400">${selectedActivityRange !== 'ALL' ? '1 Date' : `${displayedGroups.length} Dates`}</td>
      </tr>
    `;
  }
}

function loadMoreStockMovements() {
  stockMovementsLimit += 50;
  renderStockMovementsTable();
  lucide.createIcons();
}

function renderStockMovementsTable() {
  const tbody = document.getElementById('stockMovementsTableBody');
  const titleEl = document.getElementById('stockMovementsTitle');
  const subEl = document.getElementById('stockMovementsSubtitle');
  const totalInEl = document.getElementById('stockMovementsTotalInBadge');
  const totalOutEl = document.getElementById('stockMovementsTotalOutBadge');
  const countEl = document.getElementById('stockMovementsCountBadge');
  const loadMoreWrap = document.getElementById('stockMovementsLoadMoreWrap');
  if (!tbody) return;

  const todayKey = toDateKey(new Date());
  const yesterday = new Date();
  yesterday.setDate(yesterday.getDate() - 1);
  const yesterdayKey = toDateKey(yesterday);
  const d7 = new Date();
  d7.setDate(d7.getDate() - 7);
  const d7Key = toDateKey(d7);
  const d30 = new Date();
  d30.setDate(d30.getDate() - 30);
  const d30Key = toDateKey(d30);

  const stockEvents = computedActivityEvents.filter((ev) => {
    if (ev.action !== 'STOCK_IN' && ev.action !== 'STOCK_OUT') return false;

    if (stockMovementsFilter !== 'ALL' && ev.action !== stockMovementsFilter) {
      return false;
    }

    if (selectedActivityRange === 'TODAY') {
      if (ev.dateKey !== todayKey) return false;
    } else if (selectedActivityRange === 'YESTERDAY') {
      if (ev.dateKey !== yesterdayKey) return false;
    } else if (selectedActivityRange === '7DAYS') {
      if (ev.dateKey < d7Key) return false;
    } else if (selectedActivityRange === '30DAYS') {
      if (ev.dateKey < d30Key) return false;
    } else if (selectedActivityRange !== 'ALL') {
      if (ev.dateKey !== selectedActivityRange) return false;
    }

    if (activitySearchQuery) {
      const q = activitySearchQuery.toLowerCase();
      const matchSku = (ev.sku || '').toLowerCase().includes(q);
      const matchName = (ev.itemName || '').toLowerCase().includes(q);
      const matchCat = (ev.category || '').toLowerCase().includes(q);
      const matchUser = (ev.user || '').toLowerCase().includes(q);
      const matchReason = (ev.reason || '').toLowerCase().includes(q);
      const matchLoc = (ev.location || '').toLowerCase().includes(q);
      const matchDetails = (ev.details || '').toLowerCase().includes(q);
      if (!matchSku && !matchName && !matchCat && !matchUser && !matchReason && !matchLoc && !matchDetails) {
        return false;
      }
    }

    return true;
  });

  let sumIn = 0;
  let sumOut = 0;
  stockEvents.forEach(ev => {
    const q = Number(ev.qtyChanged || ev.quantity || 0) || 0;
    if (ev.action === 'STOCK_IN') sumIn += q;
    else sumOut += q;
  });

  if (titleEl) {
    if (stockMovementsFilter === 'STOCK_IN') {
      titleEl.textContent = 'Stock IN (+) Quantity Details';
    } else if (stockMovementsFilter === 'STOCK_OUT') {
      titleEl.textContent = 'Stock OUT (-) Quantity Details';
    } else {
      titleEl.textContent = 'Stock IN / OUT Quantity Details';
    }
  }
  if (subEl) {
    const dateNote = selectedActivityRange !== 'ALL' ? ` • Date: ${selectedActivityRange}` : '';
    subEl.textContent = `Quantity added / deducted, staff member, reason & location${dateNote}`;
  }
  if (totalInEl) {
    totalInEl.textContent = `IN: +${sumIn.toLocaleString()}`;
    totalInEl.classList.toggle('hidden', stockMovementsFilter === 'STOCK_OUT');
  }
  if (totalOutEl) {
    totalOutEl.textContent = `OUT: -${sumOut.toLocaleString()}`;
    totalOutEl.classList.toggle('hidden', stockMovementsFilter === 'STOCK_IN');
  }
  if (countEl) {
    countEl.textContent = `${stockEvents.length.toLocaleString()} record${stockEvents.length === 1 ? '' : 's'}`;
  }

  if (stockEvents.length === 0) {
    let emptyMsg = 'No Stock IN / OUT movements recorded yet';
    if (stockMovementsFilter === 'STOCK_IN') emptyMsg = 'No Stock IN movements found for the selected filter';
    else if (stockMovementsFilter === 'STOCK_OUT') emptyMsg = 'No Stock OUT movements found for the selected filter';
    tbody.innerHTML = `<tr><td colspan="6" class="text-center py-8 text-slate-400 font-medium">${emptyMsg}</td></tr>`;
    if (loadMoreWrap) loadMoreWrap.classList.add('hidden');
    return;
  }

  const visibleEvents = stockEvents.slice(0, stockMovementsLimit);
  let html = '';

  visibleEvents.forEach((ev) => {
    const isIn = ev.action === 'STOCK_IN';
    const qtyVal = Number(ev.qtyChanged || ev.quantity || 0) || 0;
    const hasFlow = ev.previousQty !== null && ev.previousQty !== undefined && ev.newQty !== null && ev.newQty !== undefined;
    const safeKey = escapeHtml(ev.itemKey || '').replace(/'/g, "\\'");

    const typeBadge = isIn
      ? `<span class="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-emerald-100 text-emerald-800 border border-emerald-200">+ IN</span>`
      : `<span class="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-amber-100 text-amber-900 border border-amber-200">- OUT</span>`;

    const photoSrc = formatPhotoSrc(ev.photo_url);
    const photoHtml = photoSrc
      ? `<img src="${photoSrc}" alt="${escapeHtml(ev.itemName)}" class="w-8 h-8 rounded-lg object-cover bg-slate-100 border border-slate-200 shrink-0 cursor-pointer" onclick="openLightbox('${photoSrc}')" />`
      : `<div class="w-8 h-8 rounded-lg bg-slate-100 border border-slate-200 flex items-center justify-center text-slate-400 shrink-0"><i data-lucide="package" class="w-3.5 h-3.5"></i></div>`;

    const reasonText = ev.reason ? escapeHtml(ev.reason) : '';
    const locationBadge = ev.location
      ? `<span class="inline-flex items-center gap-0.5 px-1.5 py-0.5 rounded-md text-[10px] font-semibold bg-indigo-50 text-indigo-700 border border-indigo-200 ml-1">${escapeHtml(ev.location)}</span>`
      : '';
    const fallbackDetails = !reasonText && !ev.location && ev.details
      ? `<span class="text-slate-500">${escapeHtml(ev.details)}</span>`
      : '';
    const detailsHtml = (reasonText || locationBadge || fallbackDetails)
      ? `<div class="text-xs text-slate-700">${reasonText}${locationBadge}${fallbackDetails}</div>`
      : `<span class="text-slate-400">-</span>`;

    html += `
      <tr class="hover:bg-slate-50/80 transition-colors">
        <td class="py-2.5 px-4 whitespace-nowrap">
          <div class="font-semibold text-slate-800">${escapeHtml(formatDisplayDate(ev.dateKey))}</div>
          <div class="text-[10px] font-mono text-slate-400">${escapeHtml(ev.timeStr || '--:--')}</div>
        </td>
        <td class="py-2.5 px-3 text-center whitespace-nowrap">
          ${typeBadge}
        </td>
        <td class="py-2.5 px-4">
          <div class="flex items-center gap-2.5">
            ${photoHtml}
            <div class="min-w-0">
              <div class="font-bold text-slate-900 truncate max-w-[220px] hover:text-blue-600 cursor-pointer" onclick="openDetailDrawer('${safeKey}')">
                ${escapeHtml(ev.itemName || 'Item')}
              </div>
              <div class="text-[10px] font-mono text-slate-500 truncate max-w-[180px]">
                SKU: ${escapeHtml(ev.sku || '-')}
              </div>
            </div>
          </div>
        </td>
        <td class="py-2.5 px-3 text-center whitespace-nowrap">
          <div class="inline-flex flex-col items-center">
            <span class="text-sm font-extrabold ${isIn ? 'text-emerald-700' : 'text-amber-800'}">
              ${isIn ? '+' : '-'}${qtyVal.toLocaleString()}
            </span>
            ${hasFlow ? `<span class="text-[10px] font-medium text-slate-500">${ev.previousQty} ➔ ${ev.newQty}</span>` : ''}
          </div>
        </td>
        <td class="py-2.5 px-3 whitespace-nowrap">
          <span class="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-lg text-xs font-semibold bg-slate-100 text-slate-800 border border-slate-200">
            <i data-lucide="user" class="w-3 h-3 text-slate-500"></i>
            <span>${escapeHtml(ev.user || 'Admin')}</span>
          </span>
        </td>
        <td class="py-2.5 px-4 hidden md:table-cell max-w-[280px]">
          ${detailsHtml}
        </td>
      </tr>
    `;
  });

  tbody.innerHTML = html;

  if (loadMoreWrap) {
    if (stockEvents.length > visibleEvents.length) {
      loadMoreWrap.classList.remove('hidden');
    } else {
      loadMoreWrap.classList.add('hidden');
    }
  }
}

// --------------------------------------------------------------------------
// EXPORT ACTIVITY LOG TO CSV
// --------------------------------------------------------------------------
function exportActivityToCsv() {
  if (!filteredActivityEvents || filteredActivityEvents.length === 0) {
    showToast("No activity events available to export", "info");
    return;
  }

  const headers = [
    "Timestamp",
    "Date",
    "Time",
    "Action",
    "SKU",
    "Item Name",
    "Category",
    "Model",
    "Qty Changed",
    "Previous Qty",
    "New Qty",
    "Price",
    "Recorded By",
    "Reason",
    "Location",
    "Details",
    "Database Key"
  ];

  const rows = filteredActivityEvents.map((ev) => [
    ev.timestamp,
    `"${ev.dateKey || ''}"`,
    `"${ev.timeStr || ''}"`,
    `"${ev.action}"`,
    `"${(ev.sku || '').replace(/"/g, '""')}"`,
    `"${(ev.itemName || '').replace(/"/g, '""')}"`,
    `"${(ev.category || '').replace(/"/g, '""')}"`,
    `"${(ev.model || '').replace(/"/g, '""')}"`,
    ev.action === 'STOCK_OUT' ? -(Number(ev.qtyChanged || ev.quantity) || 0) : (ev.qtyChanged ?? ev.quantity ?? 0),
    ev.previousQty ?? '',
    ev.newQty ?? '',
    ev.price,
    `"${(ev.user || '').replace(/"/g, '""')}"`,
    `"${(ev.reason || '').replace(/"/g, '""')}"`,
    `"${(ev.location || '').replace(/"/g, '""')}"`,
    `"${(ev.details || '').replace(/"/g, '""')}"`,
    `"${ev.itemKey || ''}"`
  ]);

  const csvContent = "data:text/csv;charset=utf-8,"
    + [headers.join(','), ...rows.map(r => r.join(','))].join('\n');

  const encodedUri = encodeURI(csvContent);
  const link = document.createElement("a");
  const dateTag = selectedActivityRange !== 'ALL' ? selectedActivityRange : 'All_Dates';
  link.setAttribute("href", encodedUri);
  link.setAttribute("download", `Wijaya_Inventory_Activity_Log_${dateTag}.csv`);
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);

  showToast(`Exported ${filteredActivityEvents.length} log events to CSV`, "success");
}

// --------------------------------------------------------------------------
// DELETE / REMOVE ITEM HANDLERS & AUDIT LOGGING
// --------------------------------------------------------------------------
function handleDrawerDeleteClick() {
  if (!activeDrawerItem) return;
  openDeleteModal(activeDrawerItem._key);
}

function handleEditModalDeleteClick() {
  const key = document.getElementById('editItemKey').value;
  if (!key) return;
  closeEditModal();
  openDeleteModal(key);
}

function openDeleteModal(itemKey) {
  if (!canCurrentUserDeleteItems()) {
    showToast("Permission denied: Only Admin or Stock Manager can delete items.", "error");
    return;
  }
  pendingDeleteItemKey = itemKey;
  const item = allItems.find(x => x._key === itemKey);
  if (!item) return;

  const skuEl = document.getElementById('deleteModalSku');
  const nameEl = document.getElementById('deleteModalName');
  const catEl = document.getElementById('deleteModalCategory');

  if (skuEl) skuEl.textContent = item.sku || item.item_code || '-';
  if (nameEl) nameEl.textContent = item.item_name || 'Unnamed Item';
  if (catEl) catEl.textContent = item.category || 'General';

  const modal = document.getElementById('deleteModal');
  if (modal) modal.classList.remove('hidden');
  lucide.createIcons();
}

function closeDeleteModal() {
  const modal = document.getElementById('deleteModal');
  if (modal) modal.classList.add('hidden');
  pendingDeleteItemKey = null;
}

async function executeDeleteItem() {
  if (!pendingDeleteItemKey) return;
  if (!canCurrentUserDeleteItems()) {
    showToast("Permission denied: Only Admin or Stock Manager can delete items.", "error");
    closeDeleteModal();
    return;
  }
  const key = pendingDeleteItemKey;
  const item = allItems.find(x => x._key === key);
  const confirmBtn = document.getElementById('confirmDeleteBtn');

  if (confirmBtn) {
    confirmBtn.disabled = true;
    confirmBtn.innerHTML = '<i data-lucide="loader-2" class="w-3.5 h-3.5 animate-spin"></i><span>Deleting...</span>';
    lucide.createIcons();
  }

  const activePath = window.currentDbPath || 'vijaya_holding/items';
  const targetPath = `${activePath}/${key}`;
  const actorName = getAuthenticatedUserName();
  const actorUid = getAuthenticatedUserId();
  const now = Date.now();
  const logPayload = {
    action: 'DELETED',
    item_key: key,
    sku: item?.sku || item?.item_code || '',
    item_name: item?.item_name || '',
    category: item?.category || '',
    quantity: item?.quantity || item?.itemQuantity || 0,
    price: item?.price || item?.itemRetailPrice || 0,
    timestamp: now,
    created_at: now,
    user: actorName,
    user_name: actorName,
    user_id: actorUid,
    details: `Item deleted from inventory dashboard by ${actorName}`
  };

  try {
    if (firebaseDb) {
      // Remove from RTDB items node
      await firebaseDb.ref(targetPath).remove();

      // Push permanent deletion audit log
      try {
        await firebaseDb.ref('vijaya_holding/activity_logs').push(logPayload);
      } catch (logErr) {
        console.warn("Activity log push notice:", logErr);
      }
    } else {
      // Fallback REST DELETE
      await rtdbFetch(`/${targetPath}.json`, { method: 'DELETE' });
    }

    // Add to local activity logs
    activityLogs.unshift(logPayload);

    // Remove from local allItems
    const idx = allItems.findIndex(x => x._key === key);
    if (idx !== -1) {
      allItems.splice(idx, 1);
    }
    totalDbCount = Math.max(0, totalDbCount - 1);
    updateTotalCountBadges(totalDbCount);
    safeCacheItems(allItems);
    applyFilters(false);
    computeActivityData();
    if (currentMainTab === 'activity') {
      renderActivityView();
    }

    closeDeleteModal();
    closeDetailDrawer();
    showToast(`Item "${item?.item_name || 'Item'}" successfully deleted and logged.`, "success");
  } catch (err) {
    console.error("Error deleting item:", err);
    showToast("Failed to delete item: " + err.message, "error");
  } finally {
    if (confirmBtn) {
      confirmBtn.disabled = false;
      confirmBtn.innerHTML = '<i data-lucide="trash-2" class="w-3.5 h-3.5"></i><span>Confirm Delete</span>';
      lucide.createIcons();
    }
  }
}

// --------------------------------------------------------------------------
// HTML ESCAPING HELPER
// --------------------------------------------------------------------------
function escapeHtml(str) {
  if (!str) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#039;');
}

// --------------------------------------------------------------------------
// KEYBOARD NAVIGATION & MODAL DISMISSAL
// --------------------------------------------------------------------------
window.addEventListener('keydown', (e) => {
  // Escape closes open modals and drawers
  if (e.key === 'Escape') {
    const qpModal = document.getElementById('quickPriceModal');
    if (qpModal && !qpModal.classList.contains('hidden')) {
      closeQuickPriceModal();
      return;
    }
    const lightbox = document.getElementById('lightboxModal');
    if (lightbox && !lightbox.classList.contains('hidden')) {
      closeLightbox();
      return;
    }
    const drawer = document.getElementById('detailDrawer');
    if (drawer && !drawer.classList.contains('hidden')) {
      closeDetailDrawer();
      return;
    }
    closeDeleteModal();
    closeDateItemsModal();
    closeApprovalModal();
    closeAddModal();
    closeEditModal();
    return;
  }

  // Quick Price Modal keyboard shortcuts
  const qpModal = document.getElementById('quickPriceModal');
  const qpOpen = qpModal && !qpModal.classList.contains('hidden');
  if (qpOpen) {
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      saveQuickPrice(e, true);
      return;
    }
    if ((e.key === 'ArrowLeft' || e.key === 'ArrowUp') && (e.altKey || e.ctrlKey)) {
      e.preventDefault();
      navigateQuickPrice(-1);
      return;
    }
    if ((e.key === 'ArrowRight' || e.key === 'ArrowDown') && (e.altKey || e.ctrlKey)) {
      e.preventDefault();
      navigateQuickPrice(1);
      return;
    }
  }

  // Handle Escape cleanly for Edit Modal in-place views (Confirm -> Stock IN/OUT -> Edit)
  if (e.key === 'Escape') {
    const editModalEl = document.getElementById('editModal');
    if (editModalEl && !editModalEl.classList.contains('hidden')) {
      const confirmView = document.getElementById('webStockConfirmView');
      if (confirmView && !confirmView.classList.contains('hidden')) {
        closeWebStockConfirmModal();
        return;
      }
      const stockView = document.getElementById('webStockInOutView');
      if (stockView && !stockView.classList.contains('hidden')) {
        closeWebStockInOutModal();
        return;
      }
      closeEditModal();
      return;
    }
  }

  // Don't paginate if user is typing in an input, textarea, or select
  const activeTag = document.activeElement ? document.activeElement.tagName.toLowerCase() : '';
  if (activeTag === 'input' || activeTag === 'textarea' || activeTag === 'select') return;

  // Don't paginate if a modal, drawer, or lightbox is open
  const addModal = document.getElementById('addModal');
  const editModal = document.getElementById('editModal');
  const drawer = document.getElementById('detailDrawer');
  const lightbox = document.getElementById('lightboxModal');
  const dateItemsModal = document.getElementById('dateItemsModal');
  const deleteModal = document.getElementById('deleteModal');
  const approvalModal = document.getElementById('approvalModal');
  const addModalOpen = addModal && !addModal.classList.contains('hidden');
  const editModalOpen = editModal && !editModal.classList.contains('hidden');
  const drawerOpen = drawer && !drawer.classList.contains('hidden');
  const lightboxOpen = lightbox && !lightbox.classList.contains('hidden');
  const dateItemsModalOpen = dateItemsModal && !dateItemsModal.classList.contains('hidden');
  const deleteModalOpen = deleteModal && !deleteModal.classList.contains('hidden');
  const approvalModalOpen = approvalModal && !approvalModal.classList.contains('hidden');
  if (addModalOpen || editModalOpen || drawerOpen || lightboxOpen || dateItemsModalOpen || deleteModalOpen || approvalModalOpen || qpOpen) return;

  if (e.key === 'ArrowLeft') {
    goToPage(currentPage - 1);
  } else if (e.key === 'ArrowRight') {
    goToPage(currentPage + 1);
  }
});

// --------------------------------------------------------------------------
// ADMIN APPROVAL NOTIFICATIONS & MANUAL FLAG REMOVAL
// --------------------------------------------------------------------------
function isItemApprovalPending(item) {
  if (!item || typeof item !== 'object') return false;
  const raw = item.need_admin_approval;
  return raw === true || String(raw || '').trim().toLowerCase() === 'true';
}

function getPendingApprovalItems() {
  return allItems
    .filter(isItemApprovalPending)
    .sort((a, b) => {
      const tA = Number(a.admin_approval_requested_at || a.updated_at || a.timestamp || 0);
      const tB = Number(b.admin_approval_requested_at || b.updated_at || b.timestamp || 0);
      return tB - tA;
    });
}

function formatApprovalTime(rawTs) {
  const num = Number(rawTs || 0);
  if (!num || Number.isNaN(num)) return '';
  try {
    return new Date(num).toLocaleString(undefined, {
      month: 'short',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit'
    });
  } catch (_) {
    return '';
  }
}

function updateApprovalNotifications() {
  const pendingItems = getPendingApprovalItems();
  const pendingUsers = getPendingSignupUsers();
  const count = pendingItems.length + pendingUsers.length;

  const countBadge = document.getElementById('approvalNotifCount');
  const bellBtn = document.getElementById('approvalNotifBtn');
  const modalCountBadge = document.getElementById('approvalModalCountBadge');

  if (countBadge) {
    countBadge.textContent = count > 99 ? '99+' : String(count);
    if (count > 0) {
      countBadge.classList.remove('hidden');
    } else {
      countBadge.classList.add('hidden');
    }
  }

  if (bellBtn) {
    if (count > 0) {
      bellBtn.classList.add('text-amber-700', 'bg-amber-50');
      bellBtn.classList.remove('text-slate-500');
      const parts = [];
      if (pendingUsers.length > 0) {
        parts.push(`${pendingUsers.length} user signup${pendingUsers.length === 1 ? '' : 's'}`);
      }
      if (pendingItems.length > 0) {
        parts.push(`${pendingItems.length} item${pendingItems.length === 1 ? '' : 's'}`);
      }
      bellBtn.title = `${parts.join(', ')} waiting for Admin Approval`;
    } else {
      bellBtn.classList.remove('text-amber-700', 'bg-amber-50');
      bellBtn.classList.add('text-slate-500');
      bellBtn.title = 'Admin Approval & Signup Notifications (0)';
    }
  }

  if (modalCountBadge) {
    modalCountBadge.textContent = String(count);
  }

  // If approval modal is open, keep it synced live
  const modal = document.getElementById('approvalModal');
  if (modal && !modal.classList.contains('hidden')) {
    renderApprovalModalList();
  }

  // If edit modal is open, keep its banner synced live
  const editModal = document.getElementById('editModal');
  if (editModal && !editModal.classList.contains('hidden')) {
    const keyEl = document.getElementById('editItemKey');
    const currentKey = keyEl ? keyEl.value : '';
    if (currentKey) {
      const currentItem = allItems.find((it) => it._key === currentKey);
      if (currentItem) updateEditModalApprovalBanner(currentItem);
    }
  }
}

function updateEditModalApprovalBanner(item) {
  const banner = document.getElementById('editApprovalBanner');
  const commentEl = document.getElementById('editApprovalComment');
  const metaEl = document.getElementById('editApprovalMeta');
  if (!banner) return;

  if (isItemApprovalPending(item)) {
    const comment = String(item.admin_approval_comment || '').trim();
    const reqBy = String(item.admin_approval_requested_by || '').trim();
    const reqTime = formatApprovalTime(item.admin_approval_requested_at);
    const metaParts = [];
    if (reqBy) metaParts.push(`By ${reqBy}`);
    if (reqTime) metaParts.push(reqTime);

    if (commentEl) {
      commentEl.textContent = comment ? `Comment: ${comment}` : 'No comment provided.';
    }
    if (metaEl) {
      metaEl.textContent = metaParts.length > 0 ? `(${metaParts.join(' • ')})` : '';
    }
    banner.classList.remove('hidden');
  } else {
    banner.classList.add('hidden');
  }
}

function openApprovalModal() {
  if (isCurrentUserAdmin()) {
    attachUsersListener();
  }
  renderApprovalModalList();
  const modal = document.getElementById('approvalModal');
  if (modal) modal.classList.remove('hidden');
  lucide.createIcons();
}

function closeApprovalModal() {
  const modal = document.getElementById('approvalModal');
  if (modal) modal.classList.add('hidden');
}

function renderApprovalModalList() {
  const listEl = document.getElementById('approvalModalList');
  const modalCountBadge = document.getElementById('approvalModalCountBadge');
  if (!listEl) return;

  const pendingUsers = getPendingSignupUsers();
  const pendingItems = getPendingApprovalItems();
  const totalCount = pendingUsers.length + pendingItems.length;
  if (modalCountBadge) modalCountBadge.textContent = String(totalCount);

  if (totalCount === 0) {
    listEl.innerHTML = `
      <div class="py-12 text-center">
        <div class="w-12 h-12 rounded-2xl bg-emerald-50 text-emerald-600 flex items-center justify-center mx-auto mb-3 border border-emerald-200">
          <i data-lucide="check-circle-2" class="w-6 h-6"></i>
        </div>
        <h3 class="text-sm font-bold text-slate-800">All Caught Up!</h3>
        <p class="text-xs text-slate-500 mt-1">There are no pending user signup requests or item approvals.</p>
      </div>
    `;
    lucide.createIcons();
    return;
  }

  let html = '';

  // 1. Pending User Signup Requests (Admin only)
  if (pendingUsers.length > 0) {
    html += `
      <div class="space-y-2.5">
        <div class="flex items-center justify-between">
          <div class="text-[11px] font-bold uppercase tracking-wider text-blue-700 flex items-center gap-1.5">
            <i data-lucide="user-plus" class="w-3.5 h-3.5"></i>
            <span>New User Signup Requests (${pendingUsers.length})</span>
          </div>
          <button
            type="button"
            onclick="closeApprovalModal(); switchMainTab('users');"
            class="text-[11px] font-semibold text-blue-600 hover:underline cursor-pointer"
          >
            Open Users Tab &rarr;
          </button>
        </div>
        ${pendingUsers.map((u) => {
          const safeUidAttr = escapeHtml(u.uid).replace(/'/g, "\\'");
          const safeUidId = encodeURIComponent(u.uid);
          const modalSelectId = `modalPendingRole_${safeUidId}`;
          const reqTimeStr = u.requested_at ? new Date(u.requested_at).toLocaleString() : 'Just now';
          return `
            <div class="bg-white border border-blue-200 rounded-xl p-3.5 sm:p-4 shadow-2xs hover:border-blue-400 transition-colors">
              <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                <div class="flex items-center gap-3 min-w-0">
                  <div class="w-10 h-10 rounded-full bg-blue-100 border border-blue-200 text-blue-800 font-bold text-xs flex items-center justify-center shrink-0">
                    ${escapeHtml(getUserInitials(u.username))}
                  </div>
                  <div class="min-w-0">
                    <div class="flex items-center gap-1.5 flex-wrap">
                      <span class="text-sm font-bold text-slate-900 truncate">${escapeHtml(u.username)}</span>
                      <span class="text-[10px] font-bold uppercase px-2 py-0.5 rounded-full bg-amber-100 text-amber-800 border border-amber-200">Signup Pending</span>
                    </div>
                    <div class="text-xs text-slate-600 truncate">${escapeHtml(u.email)}</div>
                    <div class="text-[10px] text-slate-400 mt-0.5">Requested: ${escapeHtml(reqTimeStr)}</div>
                  </div>
                </div>
                <div class="flex flex-wrap items-center gap-2 shrink-0">
                  <select
                    id="${modalSelectId}"
                    class="px-2.5 py-1.5 bg-slate-50 border border-slate-200 rounded-lg text-xs font-semibold text-slate-800 focus:bg-white focus:outline-none focus:ring-2 focus:ring-blue-500/20"
                  >
                    <option value="staff" selected>Staff</option>
                    <option value="stock_manager">Stock Manager</option>
                    <option value="admin">Admin</option>
                  </select>
                  <button
                    type="button"
                    onclick="approvePendingUser('${safeUidAttr}', '${modalSelectId}')"
                    class="inline-flex items-center gap-1 px-3 py-1.5 rounded-lg text-xs font-bold bg-emerald-600 hover:bg-emerald-700 text-white shadow-2xs cursor-pointer"
                  >
                    <i data-lucide="check-circle-2" class="w-3.5 h-3.5"></i>
                    <span>Approve &amp; Add</span>
                  </button>
                  <button
                    type="button"
                    onclick="rejectPendingUser('${safeUidAttr}')"
                    class="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-lg text-xs font-semibold text-red-700 bg-red-50 hover:bg-red-100 border border-red-200 cursor-pointer"
                  >
                    <i data-lucide="x-circle" class="w-3.5 h-3.5"></i>
                    <span>Reject</span>
                  </button>
                </div>
              </div>
            </div>
          `;
        }).join('')}
      </div>
    `;
  }

  // 2. Item Approval Requests
  if (pendingItems.length > 0) {
    html += `
      <div class="space-y-2.5 ${pendingUsers.length > 0 ? 'pt-3 border-t border-slate-200' : ''}">
        <div class="text-[11px] font-bold uppercase tracking-wider text-amber-800 flex items-center gap-1.5">
          <i data-lucide="shield-alert" class="w-3.5 h-3.5"></i>
          <span>Item Approval Requests (${pendingItems.length})</span>
        </div>
        ${pendingItems.map((it) => {
          const key = it._key || '';
          const name = it.item_name || 'Unnamed Item';
          const sku = it.numeric_sku || it.sku || it.item_code || '-';
          const category = it.category || '';
          const model = it.model || '';
          const qtyNum = getItemQtyNumber(it);
          const uom = it.uom || '';
          const price = it.price || it.itemRetailPrice || '0';
          const photo = it.photo_url || '';
          const photoSrc = formatPhotoSrc(photo);
          const comment = String(it.admin_approval_comment || '').trim();
          const reqBy = String(it.admin_approval_requested_by || '').trim();
          const reqTime = formatApprovalTime(it.admin_approval_requested_at || it.updated_at);

          const imgHtml = (photoSrc || (photo && (photo.startsWith('rtdb://') || photo.startsWith('firestore://'))))
            ? `<div class="w-12 h-12 rounded-xl overflow-hidden bg-slate-100 border border-slate-200 shrink-0 relative flex items-center justify-center">
                <img src="${escapeHtml(photoSrc)}" data-photo-url="${escapeHtml(photo)}" alt="Thumbnail" class="w-full h-full object-cover ${photoSrc ? '' : 'hidden'}" onerror="this.style.display='none'; if(this.nextElementSibling) this.nextElementSibling.classList.remove('hidden');" />
                <div class="${photoSrc ? 'hidden' : ''} placeholder-avatar w-full h-full flex items-center justify-center text-slate-300 absolute inset-0"><i data-lucide="package" class="w-5 h-5"></i></div>
              </div>`
            : `<div class="w-12 h-12 rounded-xl bg-slate-100 border border-slate-200 flex items-center justify-center text-slate-300 shrink-0">
                <i data-lucide="package" class="w-5 h-5"></i>
              </div>`;

          return `
            <div class="bg-white border border-amber-200 rounded-xl p-3.5 sm:p-4 shadow-2xs hover:border-amber-400 transition-colors">
              <div class="flex items-start gap-3">
                ${imgHtml}
                <div class="min-w-0 flex-1">
                  <div class="flex items-start justify-between gap-2 flex-wrap">
                    <div class="min-w-0">
                      <h4 class="text-sm font-bold text-slate-900 leading-snug break-words">${escapeHtml(name)}</h4>
                      <div class="flex items-center gap-1.5 flex-wrap mt-1">
                        <span class="font-mono text-[10px] font-semibold px-1.5 py-0.5 rounded bg-slate-100 text-slate-700 border border-slate-200">${escapeHtml(sku)}</span>
                        ${category ? `<span class="text-[10px] font-semibold px-1.5 py-0.5 rounded bg-blue-50 text-blue-700 border border-blue-100">${escapeHtml(category)}</span>` : ''}
                        ${model ? `<span class="text-[10px] text-slate-500">Model: ${escapeHtml(model)}</span>` : ''}
                        <span class="text-[10px] font-semibold px-1.5 py-0.5 rounded bg-slate-100 text-slate-700">Qty: ${qtyNum} ${escapeHtml(uom)}</span>
                        <span class="text-[10px] font-semibold text-emerald-700">Rs. ${escapeHtml(String(price))}</span>
                      </div>
                    </div>
                    <span class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-amber-100 text-amber-900 border border-amber-300 shrink-0">
                      <i data-lucide="shield-alert" class="w-3 h-3"></i> Pending
                    </span>
                  </div>

                  <!-- Comment Box -->
                  <div class="mt-2.5 p-2.5 rounded-lg bg-amber-50/80 border border-amber-200/80">
                    <div class="text-[10px] font-bold uppercase tracking-wider text-amber-800 mb-0.5">Comment</div>
                    <div class="text-xs text-slate-800 font-medium break-words">
                      ${comment ? escapeHtml(comment) : '<span class="italic text-slate-400">No comment provided</span>'}
                    </div>
                    ${(reqBy || reqTime) ? `
                      <div class="text-[10px] text-amber-800/80 mt-1 flex items-center gap-2 flex-wrap">
                        ${reqBy ? `<span>Requested by: <strong>${escapeHtml(reqBy)}</strong></span>` : ''}
                        ${reqTime ? `<span>• ${escapeHtml(reqTime)}</span>` : ''}
                      </div>
                    ` : ''}
                  </div>

                  <!-- Actions -->
                  <div class="mt-3 flex items-center justify-end gap-2 flex-wrap">
                    <button
                      type="button"
                      onclick="editItemFromApprovalModal('${escapeHtml(key)}')"
                      class="inline-flex items-center gap-1.5 px-3.5 py-1.5 bg-blue-600 hover:bg-blue-700 text-white rounded-lg text-xs font-semibold shadow-2xs transition-colors cursor-pointer"
                    >
                      <i data-lucide="edit-3" class="w-3.5 h-3.5"></i>
                      <span>Edit Item</span>
                    </button>
                  </div>
                </div>
              </div>
            </div>
          `;
        }).join('')}
      </div>
    `;
  }

  listEl.innerHTML = html;
  lucide.createIcons();
}

function editItemFromApprovalModal(key) {
  closeApprovalModal();
  openEditModal(key);
}

function removeAdminApprovalFlagFromEditModal() {
  const keyEl = document.getElementById('editItemKey');
  const key = keyEl ? keyEl.value : '';
  if (!key) return;
  removeAdminApprovalFlag(key);
}

async function removeAdminApprovalFlag(key) {
  const item = allItems.find((it) => it._key === key);
  const itemName = item ? (item.item_name || item.sku || 'this item') : 'this item';

  if (!confirm(`Remove Admin Approval flag from "${itemName}"?`)) {
    return;
  }

  const clearPayload = {
    need_admin_approval: false,
    admin_approval_comment: '',
    admin_approval_cleared_at: Date.now(),
    admin_approval_cleared_by: getAuthenticatedUserName(),
    updated_at: Date.now(),
    updated_by: getAuthenticatedUserName(),
    updated_by_uid: getAuthenticatedUserId()
  };

  // 1. Update local state immediately
  const idx = allItems.findIndex((it) => it._key === key);
  if (idx !== -1) {
    allItems[idx] = { ...allItems[idx], ...clearPayload };
    safeCacheItems(allItems);
  }
  applyFilters(false);

  // 2. Sync to Firebase RTDB
  const targetPath = `${window.currentDbPath || 'vijaya_holding/items'}/${key}`;
  const notifyPayload = { item_key: key, cleared: true, ts: Date.now() };

  const fallbackPatch = async () => {
    try {
      const res = await rtdbFetch(
        `/${targetPath}.json`,
        {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(clearPayload)
        }
      );
      if (res.ok) {
        rtdbFetch(
          '/vijaya_holding/last_approval_change.json',
          {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(notifyPayload)
          }
        ).catch(() => {});
        showToast(`Admin approval flag removed for "${itemName}"`, "success");
      } else {
        throw new Error(`HTTP ${res.status}`);
      }
    } catch (err) {
      console.warn("Remove flag REST fallback notice:", err);
      showToast("Flag cleared locally; sync will retry.", "info");
    }
  };

  if (firebaseDb) {
    try {
      await firebaseDb.ref(targetPath).update(clearPayload);
      firebaseDb.ref('vijaya_holding/last_approval_change').set(notifyPayload).catch(() => {});
      showToast(`Admin approval flag removed for "${itemName}"`, "success");
    } catch (err) {
      console.warn("Firebase SDK flag clear notice:", err);
      await fallbackPatch();
    }
  } else {
    await fallbackPatch();
  }
}

// --------------------------------------------------------------------------
// WEB STOCK IN / OUT PANEL (Mirrors Mobile Stock In/Out Sheet)
// --------------------------------------------------------------------------
const WEB_STOCK_USERS_KEY = 'wijaya_stock_user_names';
const WEB_STOCK_LAST_USER_KEY = 'wijaya_stock_last_user';
const WEB_STOCK_RESERVATION_TTL_MS = 3 * 60 * 1000; // 3 minutes
const WEB_STOCK_HEARTBEAT_MS = 45 * 1000; // 45 seconds

const WEB_STOCK_IN_PRESETS = [
  'Supplier Delivery',
  'Customer Return',
  'Branch Transfer In',
  'Stock Audit (+)',
];

const WEB_STOCK_OUT_PRESETS = [
  'Job Issue',
  'Customer Sale',
  'Technician Use',
  'Damaged / Defective',
  'Branch Transfer Out',
];

let webStockState = {
  itemKey: '',
  item: null,
  isStockIn: true,
  liveDbQty: 0,
  sessionId: '',
  otherReservedQty: 0,
  otherReservedLabel: '',
  myReservedQty: 0,
  hasReservedInSession: false,
  reservationCommitted: false,
  isSubmitting: false,
  reserveSeq: 0,
  reserveDebounceTimer: null,
  heartbeatTimer: null,
  itemRef: null,
  itemListener: null,
  resRef: null,
  resListener: null,
  locationSuggestions: [],
};

function createWebReservationSessionId() {
  const rand = Math.floor(Math.random() * 0xffffff).toString(16).padStart(6, '0');
  return `web_res_${Date.now()}_${rand}`;
}

function getSavedWebStockUsers() {
  const seen = new Set();
  const list = [];

  const pushName = (raw) => {
    const clean = String(raw || '').trim();
    if (!clean) return;
    const lower = clean.toLowerCase();
    if (seen.has(lower)) return;
    seen.add(lower);
    list.push(clean);
  };

  try {
    const last = localStorage.getItem(WEB_STOCK_LAST_USER_KEY);
    if (last) pushName(last);
    const stored = JSON.parse(localStorage.getItem(WEB_STOCK_USERS_KEY) || '[]');
    if (Array.isArray(stored)) {
      stored.forEach(pushName);
    }
  } catch (_) {}

  // Also seed suggestions from existing stock_logs / activity_logs
  [...(stockLogs || []), ...(activityLogs || [])].forEach((log) => {
    const u = String(log.user_name || log.user || '').trim();
    if (u && u.toLowerCase() !== 'staff member') {
      pushName(u);
    }
  });

  return list.slice(0, 12);
}

function saveWebStockUserName(name) {
  const clean = String(name || '').trim();
  if (!clean) return;
  try {
    localStorage.setItem(WEB_STOCK_LAST_USER_KEY, clean);
    let stored = [];
    try {
      const parsed = JSON.parse(localStorage.getItem(WEB_STOCK_USERS_KEY) || '[]');
      if (Array.isArray(parsed)) stored = parsed;
    } catch (_) {}
    const filtered = stored.filter(
      (n) => String(n || '').trim().toLowerCase() !== clean.toLowerCase()
    );
    filtered.unshift(clean);
    localStorage.setItem(WEB_STOCK_USERS_KEY, JSON.stringify(filtered.slice(0, 15)));
  } catch (_) {}
}

function renderWebStockUserSuggestions() {
  const input = document.getElementById('webStockUserName');
  const datalist = document.getElementById('webStockUserNameList');
  const chipsWrap = document.getElementById('webStockUserChips');
  const clearBtn = document.getElementById('webStockUserClearBtn');
  const currentVal = input ? input.value.trim() : '';

  if (clearBtn) {
    clearBtn.classList.toggle('hidden', !currentVal);
  }

  const users = getSavedWebStockUsers();
  if (datalist) {
    datalist.innerHTML = users
      .map((u) => `<option value="${escapeHtml(u)}"></option>`)
      .join('');
  }

  if (chipsWrap) {
    if (users.length === 0) {
      chipsWrap.classList.add('hidden');
      chipsWrap.innerHTML = '';
    } else {
      chipsWrap.classList.remove('hidden');
      chipsWrap.innerHTML = users
        .slice(0, 8)
        .map((u) => {
          const isSelected = currentVal.toLowerCase() === u.toLowerCase();
          const safeArg = escapeHtml(u).replace(/'/g, "\\'");
          return `<button type="button" onclick="pickWebStockUserName('${safeArg}')" class="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[11px] font-semibold border transition-colors cursor-pointer ${
            isSelected
              ? 'bg-blue-600 text-white border-blue-600 shadow-2xs'
              : 'bg-slate-100 hover:bg-blue-50 text-slate-700 hover:text-blue-700 border-slate-200'
          }"><i data-lucide="user" class="w-3 h-3"></i><span>${escapeHtml(u)}</span></button>`;
        })
        .join('');
      lucide.createIcons();
    }
  }
}

function pickWebStockUserName(name) {
  const input = document.getElementById('webStockUserName');
  if (input) input.value = name;
  const errEl = document.getElementById('webStockUserError');
  if (errEl) errEl.classList.add('hidden');
  renderWebStockUserSuggestions();
  updateWebStockPreviewUI();
}

function clearWebStockUserName() {
  const input = document.getElementById('webStockUserName');
  if (input) {
    input.value = '';
    input.focus();
  }
  renderWebStockUserSuggestions();
  updateWebStockPreviewUI();
}

function handleWebStockUserInput() {
  const errEl = document.getElementById('webStockUserError');
  if (errEl) errEl.classList.add('hidden');
  renderWebStockUserSuggestions();
  updateWebStockPreviewUI();
}

function parseWebItemReservations(raw, excludeSessionId) {
  if (!raw || typeof raw !== 'object') {
    return { otherReservedQty: 0, reservedByLabel: '' };
  }
  const now = Date.now();
  const excluded = String(excludeSessionId || '').trim();
  let otherQty = 0;
  const names = [];

  Object.entries(raw).forEach(([sid, val]) => {
    if (!val || typeof val !== 'object') return;
    if (excluded && sid === excluded) return;
    const qty = parseInt(val.qty, 10) || 0;
    if (qty <= 0) return;
    const exp = Number(val.expires_at || 0);
    if (exp > 0 && exp <= now) return;
    const upd = Number(val.updated_at || 0);
    if (exp <= 0 && upd > 0 && upd + WEB_STOCK_RESERVATION_TTL_MS <= now) return;

    otherQty += qty;
    const u = String(val.user || 'Another user').trim() || 'Another user';
    if (!names.includes(u)) names.push(u);
  });

  let label = '';
  if (names.length === 1) label = names[0];
  else if (names.length === 2) label = `${names[0]} & ${names[1]}`;
  else if (names.length > 2) label = `${names[0]} +${names.length - 1} others`;

  return { otherReservedQty: otherQty, reservedByLabel: label };
}

function getWebStockAvailableForMe() {
  const diff = (Number(webStockState.liveDbQty) || 0) - (Number(webStockState.otherReservedQty) || 0);
  return diff < 0 ? 0 : diff;
}

function getWebStockEnteredQty() {
  const input = document.getElementById('webStockQtyInput');
  if (!input) return 0;
  const parsed = parseInt(input.value.trim(), 10);
  return isNaN(parsed) || parsed < 0 ? 0 : parsed;
}

function openWebStockInOutModal(optionalKey) {
  if (!canCurrentUserStockInOut()) {
    showToast("Permission denied: Only Admin or Stock Manager can perform Stock IN / OUT.", "error");
    return;
  }

  const key = String(optionalKey || (document.getElementById('editItemKey')?.value || '')).trim();
  if (!key) {
    showToast("Item key not found", "error");
    return;
  }
  const item = allItems.find((it) => it._key === key);
  if (!item) {
    showToast("Item not found", "error");
    return;
  }

  // Clean up any previous listeners/reservations
  detachWebStockModalListeners(true);

  const liveQty = parseInt(String(item.quantity ?? item.itemQuantity ?? '0').trim(), 10) || 0;
  const itemLoc = String(item.location || '').trim();

  // Build unique location suggestions from catalog
  const locSet = new Set();
  if (itemLoc) locSet.add(itemLoc);
  for (const it of allItems) {
    const l = String(it.location || '').trim();
    if (l) locSet.add(l);
    if (locSet.size >= 12) break;
  }

  webStockState = {
    itemKey: key,
    item: item,
    isStockIn: true,
    liveDbQty: liveQty,
    sessionId: createWebReservationSessionId(),
    otherReservedQty: 0,
    otherReservedLabel: '',
    myReservedQty: 0,
    hasReservedInSession: false,
    reservationCommitted: false,
    isSubmitting: false,
    reserveSeq: 0,
    reserveDebounceTimer: null,
    heartbeatTimer: null,
    itemRef: null,
    itemListener: null,
    resRef: null,
    resListener: null,
    locationSuggestions: Array.from(locSet),
  };

  // Populate Header
  const name = String(item.item_name || item.itemName || 'Item').trim();
  const sku = String(item.numeric_sku || item.sku || item.item_code || '').trim();
  const model = String(item.model || '').trim();
  const nameEl = document.getElementById('webStockItemName');
  const metaEl = document.getElementById('webStockItemMeta');
  const thumbEl = document.getElementById('webStockItemThumb');
  if (nameEl) nameEl.textContent = name;
  if (metaEl) {
    const parts = [];
    if (sku) parts.push(`SKU: ${sku}`);
    if (model) parts.push(model);
    metaEl.textContent = parts.join(' • ') || `Key: ${key}`;
  }
  if (thumbEl) {
    const photoSrc = formatPhotoSrc(item.photo_url || '');
    thumbEl.innerHTML = photoSrc
      ? `<img src="${escapeHtml(photoSrc)}" alt="${escapeHtml(name)}" class="w-full h-full object-cover" />`
      : `<i data-lucide="package" class="w-5 h-5 text-slate-400"></i>`;
  }

  // Pending approval banner (read-only notice if flagged from Edit Item)
  const pendingBanner = document.getElementById('webStockPendingApprovalBanner');
  const pendingText = document.getElementById('webStockPendingApprovalText');
  if (isItemApprovalPending(item)) {
    if (pendingBanner) pendingBanner.classList.remove('hidden');
    if (pendingText) {
      const c = String(item.admin_approval_comment || '').trim();
      const by = String(item.admin_approval_requested_by || '').trim();
      pendingText.textContent = [c || 'Waiting for admin review', by ? `By ${by}` : ''].filter(Boolean).join(' • ');
    }
  } else {
    if (pendingBanner) pendingBanner.classList.add('hidden');
  }

  // Populate read-only authenticated user indicator (no manual choice)
  const authLabelEl = document.getElementById('webStockAuthUserLabel');
  const authRoleEl = document.getElementById('webStockAuthRoleBadge');
  if (authLabelEl) authLabelEl.textContent = getAuthenticatedUserName();
  if (authRoleEl) authRoleEl.textContent = getRoleDisplayLabel(getAuthenticatedUserRole());

  // Reset Qty, Reason, Location
  const qtyInput = document.getElementById('webStockQtyInput');
  const reasonInput = document.getElementById('webStockReasonInput');
  const locInput = document.getElementById('webStockLocationInput');
  if (qtyInput) qtyInput.value = '';
  if (reasonInput) reasonInput.value = '';
  if (locInput) locInput.value = itemLoc;

  // Attach live RTDB listeners for item qty & other users' reservations
  if (firebaseDb) {
    const activePath = window.currentDbPath || 'vijaya_holding/items';
    webStockState.itemRef = firebaseDb.ref(`${activePath}/${key}`);
    webStockState.itemListener = (snap) => {
      const val = snap.val();
      if (val && typeof val === 'object') {
        const freshQty = parseInt(String(val.quantity ?? val.itemQuantity ?? webStockState.liveDbQty).trim(), 10);
        if (!isNaN(freshQty) && freshQty !== webStockState.liveDbQty) {
          webStockState.liveDbQty = freshQty;
          const editQtyEl = document.getElementById('editQuantity');
          if (editQtyEl && document.getElementById('editItemKey')?.value === key) {
            editQtyEl.value = String(freshQty);
          }
          updateWebStockPreviewUI();
          scheduleWebStockReservationSync();
        }
      }
    };
    webStockState.itemRef.on('value', webStockState.itemListener);

    webStockState.resRef = firebaseDb.ref(`vijaya_holding/stock_reservations/${key}`);
    webStockState.resListener = (snap) => {
      const parsed = parseWebItemReservations(snap.val(), webStockState.sessionId);
      webStockState.otherReservedQty = parsed.otherReservedQty;
      webStockState.otherReservedLabel = parsed.reservedByLabel;
      updateWebStockPreviewUI();
      if (!webStockState.isStockIn && !webStockState.isSubmitting) {
        const entered = getWebStockEnteredQty();
        if (entered > getWebStockAvailableForMe() && webStockState.myReservedQty > 0) {
          scheduleWebStockReservationSync(true);
        }
      }
    };
    webStockState.resRef.on('value', webStockState.resListener);

    webStockState.heartbeatTimer = setInterval(() => {
      if (webStockState.isSubmitting || webStockState.isStockIn || webStockState.reservationCommitted) return;
      const entered = getWebStockEnteredQty();
      if (entered > 0 && entered <= getWebStockAvailableForMe() && webStockState.myReservedQty > 0) {
        syncWebStockReservationNow();
      }
    }, WEB_STOCK_HEARTBEAT_MS);
  }

  setWebStockMode(true);
  renderWebStockLocationChips();

  // Switch in-place inside Edit Modal (no stacked modals!)
  const editModalEl = document.getElementById('editModal');
  if (editModalEl && editModalEl.classList.contains('hidden')) {
    editModalEl.classList.remove('hidden');
  }
  switchEditModalView('stock');
  const stockView = document.getElementById('webStockInOutView');
  if (stockView) stockView.scrollTop = 0;

  // Focus user name if empty, otherwise focus quantity input directly
  setTimeout(() => {
    if (userInput && !userInput.value.trim()) {
      userInput.focus();
    } else if (qtyInput) {
      qtyInput.focus();
    }
  }, 60);
}

function detachWebStockModalListeners(releaseLock) {
  if (webStockState.reserveDebounceTimer) {
    clearTimeout(webStockState.reserveDebounceTimer);
    webStockState.reserveDebounceTimer = null;
  }
  if (webStockState.heartbeatTimer) {
    clearInterval(webStockState.heartbeatTimer);
    webStockState.heartbeatTimer = null;
  }
  if (webStockState.itemRef && webStockState.itemListener) {
    try { webStockState.itemRef.off('value', webStockState.itemListener); } catch (_) {}
  }
  if (webStockState.resRef && webStockState.resListener) {
    try { webStockState.resRef.off('value', webStockState.resListener); } catch (_) {}
  }
  webStockState.itemRef = null;
  webStockState.itemListener = null;
  webStockState.resRef = null;
  webStockState.resListener = null;

  if (
    releaseLock &&
    !webStockState.reservationCommitted &&
    webStockState.itemKey &&
    webStockState.sessionId &&
    (webStockState.myReservedQty > 0 || webStockState.hasReservedInSession)
  ) {
    releaseWebStockReservation(webStockState.itemKey, webStockState.sessionId);
  }
}

function closeWebStockInOutModal() {
  if (webStockState.isSubmitting) return;
  detachWebStockModalListeners(true);
  switchEditModalView('edit');
}

function toggleWebStockApprovalComment() {
  const cb = document.getElementById('webStockNeedApproval');
  const wrap = document.getElementById('webStockApprovalCommentWrap');
  if (!cb || !wrap) return;
  wrap.classList.toggle('hidden', !cb.checked);
  if (cb.checked) {
    document.getElementById('webStockApprovalComment')?.focus();
  }
}

function setWebStockMode(isStockIn) {
  webStockState.isStockIn = Boolean(isStockIn);

  const btnIn = document.getElementById('webStockModeBtnIn');
  const btnOut = document.getElementById('webStockModeBtnOut');
  const qtySign = document.getElementById('webStockQtySignIcon');
  const qtyInput = document.getElementById('webStockQtyInput');
  const reasonInput = document.getElementById('webStockReasonInput');
  const locInput = document.getElementById('webStockLocationInput');

  if (btnIn && btnOut) {
    if (webStockState.isStockIn) {
      btnIn.className = "py-2.5 px-2 rounded-lg text-[11px] sm:text-xs font-extrabold flex items-center justify-center gap-1 bg-emerald-600 text-white shadow-xs transition-all cursor-pointer whitespace-nowrap";
      btnOut.className = "py-2.5 px-2 rounded-lg text-[11px] sm:text-xs font-extrabold flex items-center justify-center gap-1 text-slate-600 hover:text-red-700 transition-all cursor-pointer whitespace-nowrap";
    } else {
      btnIn.className = "py-2.5 px-2 rounded-lg text-[11px] sm:text-xs font-extrabold flex items-center justify-center gap-1 text-slate-600 hover:text-emerald-700 transition-all cursor-pointer whitespace-nowrap";
      btnOut.className = "py-2.5 px-2 rounded-lg text-[11px] sm:text-xs font-extrabold flex items-center justify-center gap-1 bg-red-600 text-white shadow-xs transition-all cursor-pointer whitespace-nowrap";
    }
  }

  if (qtySign) {
    qtySign.textContent = webStockState.isStockIn ? '+' : '-';
    qtySign.className = `absolute inset-y-0 left-0 flex items-center pl-3 font-bold text-base pointer-events-none ${
      webStockState.isStockIn ? 'text-emerald-700' : 'text-red-700'
    }`;
  }
  if (qtyInput) {
    qtyInput.className = `w-full h-full pl-7 pr-3 py-2 bg-white border-2 rounded-xl text-base font-extrabold text-slate-900 text-center focus:outline-none focus:ring-2 ${
      webStockState.isStockIn
        ? 'border-emerald-600 focus:ring-emerald-500/20'
        : 'border-red-600 focus:ring-red-500/20'
    }`;
  }
  if (reasonInput) {
    reasonInput.placeholder = webStockState.isStockIn
      ? 'e.g. Supplier delivery, Customer return'
      : 'e.g. Job issue, Customer sale';
  }
  if (locInput) {
    locInput.placeholder = webStockState.isStockIn
      ? 'e.g. Main Store, Rack A1, Branch'
      : 'e.g. Workshop, Galle Branch, Counter';
  }

  renderWebStockReasonPresets();
  updateWebStockPreviewUI();
  scheduleWebStockReservationSync(true);
}

function renderWebStockReasonPresets() {
  const wrap = document.getElementById('webStockReasonPresets');
  const reasonInput = document.getElementById('webStockReasonInput');
  if (!wrap) return;

  const presets = webStockState.isStockIn ? WEB_STOCK_IN_PRESETS : WEB_STOCK_OUT_PRESETS;
  const current = reasonInput ? reasonInput.value.trim() : '';

  wrap.innerHTML = presets
    .map((p) => {
      const selected = current === p;
      const safeArg = escapeHtml(p).replace(/'/g, "\\'");
      const activeCls = webStockState.isStockIn
        ? 'bg-emerald-600 text-white border-emerald-600'
        : 'bg-red-600 text-white border-red-600';
      return `<button type="button" onclick="pickWebStockReason('${safeArg}')" class="px-2.5 py-1 rounded-full text-[11px] font-semibold border transition-colors cursor-pointer ${
        selected
          ? activeCls
          : 'bg-slate-100 hover:bg-slate-200/80 text-slate-700 border-slate-200'
      }">${escapeHtml(p)}</button>`;
    })
    .join('');
}

function pickWebStockReason(preset) {
  const input = document.getElementById('webStockReasonInput');
  if (input) input.value = preset;
  renderWebStockReasonPresets();
}

function renderWebStockLocationChips() {
  const wrap = document.getElementById('webStockLocationChips');
  const input = document.getElementById('webStockLocationInput');
  const clearBtn = document.getElementById('webStockLocationClearBtn');
  const current = input ? input.value.trim() : '';

  if (clearBtn) clearBtn.classList.toggle('hidden', !current);
  if (!wrap) return;

  const locs = webStockState.locationSuggestions || [];
  if (locs.length === 0) {
    wrap.classList.add('hidden');
    wrap.innerHTML = '';
    return;
  }

  wrap.classList.remove('hidden');
  wrap.innerHTML = locs
    .slice(0, 10)
    .map((loc) => {
      const selected = current === loc;
      const safeArg = escapeHtml(loc).replace(/'/g, "\\'");
      return `<button type="button" onclick="pickWebStockLocation('${safeArg}')" class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold border transition-colors cursor-pointer ${
        selected
          ? 'bg-indigo-600 text-white border-indigo-600'
          : 'bg-slate-100 hover:bg-indigo-50 text-slate-700 hover:text-indigo-700 border-slate-200'
      }"><i data-lucide="map-pin" class="w-3 h-3"></i><span>${escapeHtml(loc)}</span></button>`;
    })
    .join('');
  lucide.createIcons();
}

function pickWebStockLocation(loc) {
  const input = document.getElementById('webStockLocationInput');
  if (input) input.value = loc;
  renderWebStockLocationChips();
}

function clearWebStockLocation() {
  const input = document.getElementById('webStockLocationInput');
  if (input) input.value = '';
  renderWebStockLocationChips();
}

function handleWebStockQtyInput(el) {
  // Keep digits only
  const cleaned = String(el.value || '').replace(/[^0-9]/g, '');
  if (el.value !== cleaned) el.value = cleaned;
  updateWebStockPreviewUI();
  scheduleWebStockReservationSync(false);
}

function updateWebStockPreviewUI() {
  const enteredQty = getWebStockEnteredQty();
  const availForMe = getWebStockAvailableForMe();
  const baseQty = webStockState.isStockIn ? webStockState.liveDbQty : availForMe;
  const previewQty = webStockState.isStockIn
    ? (webStockState.liveDbQty + enteredQty)
    : (availForMe - enteredQty);
  const isNegative = !webStockState.isStockIn && previewQty < 0;

  const previewBox = document.getElementById('webStockPreviewBox');
  const baseLabel = document.getElementById('webStockBaseLabel');
  const currentVal = document.getElementById('webStockCurrentVal');
  const previewVal = document.getElementById('webStockPreviewVal');
  const negWarn = document.getElementById('webStockNegativeWarning');
  const otherBox = document.getElementById('webStockOtherReservedBox');
  const otherText = document.getElementById('webStockOtherReservedText');
  const myBox = document.getElementById('webStockMyReservedBox');
  const myText = document.getElementById('webStockMyReservedText');
  const submitBtn = document.getElementById('webStockSubmitBtn');
  const submitText = document.getElementById('webStockSubmitBtnText');

  if (previewBox) {
    previewBox.className = `rounded-xl px-4 py-3 transition-colors border ${
      isNegative
        ? 'bg-red-50 border-red-300'
        : 'bg-slate-100 border-slate-200'
    }`;
  }
  if (baseLabel) {
    baseLabel.textContent = (!webStockState.isStockIn && webStockState.otherReservedQty > 0)
      ? 'Available Stock'
      : 'Current Stock';
  }
  if (currentVal) currentVal.textContent = String(baseQty);
  if (previewVal) {
    previewVal.textContent = String(previewQty);
    previewVal.className = `text-xl font-extrabold leading-tight ${
      isNegative
        ? 'text-red-600'
        : (webStockState.isStockIn ? 'text-emerald-700' : 'text-red-700')
    }`;
  }

  if (otherBox && otherText) {
    if (webStockState.otherReservedQty > 0) {
      otherBox.classList.remove('hidden');
      otherText.textContent = `DB Stock: ${webStockState.liveDbQty} • ${webStockState.otherReservedQty} reserved by ${webStockState.otherReservedLabel || 'another user'}`;
    } else {
      otherBox.classList.add('hidden');
    }
  }

  if (myBox && myText) {
    if (!webStockState.isStockIn && webStockState.myReservedQty > 0) {
      myBox.classList.remove('hidden');
      myText.textContent = `Reserved for you: ${webStockState.myReservedQty} (confirm to deduct from DB)`;
    } else {
      myBox.classList.add('hidden');
    }
  }

  if (negWarn) {
    if (isNegative) {
      negWarn.classList.remove('hidden');
      negWarn.textContent = webStockState.otherReservedQty > 0
        ? `Available stock is only ${availForMe} (${webStockState.otherReservedQty} reserved by ${webStockState.otherReservedLabel}) — cannot take out ${enteredQty}!`
        : `Available stock is only ${availForMe} — cannot take out ${enteredQty}!`;
    } else {
      negWarn.classList.add('hidden');
      negWarn.textContent = '';
    }
  }

  if (submitBtn && submitText) {
    submitBtn.disabled = enteredQty <= 0 || isNegative || webStockState.isSubmitting;
    submitBtn.className = `w-full py-3 rounded-xl text-sm font-extrabold text-white disabled:bg-slate-300 disabled:text-slate-500 disabled:cursor-not-allowed shadow-sm transition-all cursor-pointer flex items-center justify-center gap-2 ${
      webStockState.isStockIn
        ? 'bg-emerald-600 hover:bg-emerald-700'
        : 'bg-red-600 hover:bg-red-700'
    }`;
    submitText.textContent = webStockState.isSubmitting
      ? 'Updating Stock...'
      : (webStockState.isStockIn ? `Stock IN (+${enteredQty})` : `Stock OUT (-${enteredQty})`);
  }
}

function scheduleWebStockReservationSync(immediate = false) {
  if (webStockState.reserveDebounceTimer) {
    clearTimeout(webStockState.reserveDebounceTimer);
    webStockState.reserveDebounceTimer = null;
  }
  if (webStockState.isSubmitting || webStockState.reservationCommitted || !webStockState.itemKey) return;

  const entered = getWebStockEnteredQty();
  const avail = getWebStockAvailableForMe();
  const shouldHold = !webStockState.isStockIn && entered > 0 && entered <= avail;

  if (!shouldHold) {
    if (webStockState.myReservedQty > 0 || webStockState.hasReservedInSession) {
      webStockState.reserveSeq++;
      webStockState.myReservedQty = 0;
      webStockState.hasReservedInSession = false;
      updateWebStockPreviewUI();
      releaseWebStockReservation(webStockState.itemKey, webStockState.sessionId);
    }
    return;
  }

  if (immediate) {
    syncWebStockReservationNow();
  } else {
    webStockState.reserveDebounceTimer = setTimeout(() => {
      syncWebStockReservationNow();
    }, 160);
  }
}

async function syncWebStockReservationNow() {
  if (!firebaseDb || !webStockState.itemKey || !webStockState.sessionId) return { success: true };
  if (webStockState.isSubmitting || webStockState.reservationCommitted) return { success: true };

  const entered = getWebStockEnteredQty();
  if (webStockState.isStockIn || entered <= 0) {
    if (webStockState.myReservedQty > 0 || webStockState.hasReservedInSession) {
      webStockState.myReservedQty = 0;
      webStockState.hasReservedInSession = false;
      updateWebStockPreviewUI();
      await releaseWebStockReservation(webStockState.itemKey, webStockState.sessionId);
    }
    return { success: true };
  }

  const seq = ++webStockState.reserveSeq;
  const userName = getAuthenticatedUserName();
  const userId = getAuthenticatedUserId() || 'web';
  const itemResRef = firebaseDb.ref(`vijaya_holding/stock_reservations/${webStockState.itemKey}`);
  const sessionRef = itemResRef.child(webStockState.sessionId);
  let insufficient = false;
  let availForMe = webStockState.liveDbQty;
  let otherLabel = '';
  let otherQty = 0;

  try {
    const tx = await itemResRef.transaction((currentData) => {
      insufficient = false;
      const now = Date.now();
      const cleaned = {};
      if (currentData && typeof currentData === 'object') {
        Object.entries(currentData).forEach(([sid, val]) => {
          if (!val || typeof val !== 'object') return;
          const q = parseInt(val.qty, 10) || 0;
          const exp = Number(val.expires_at || 0);
          if (q > 0 && (exp === 0 || exp > now)) {
            cleaned[sid] = { ...val };
          }
        });
      }
      const parsed = parseWebItemReservations(cleaned, webStockState.sessionId);
      otherQty = parsed.otherReservedQty;
      otherLabel = parsed.reservedByLabel;
      availForMe = Math.max(0, webStockState.liveDbQty - otherQty);

      if (entered > availForMe) {
        insufficient = true;
        delete cleaned[webStockState.sessionId];
        return Object.keys(cleaned).length > 0 ? cleaned : null;
      }

      cleaned[webStockState.sessionId] = {
        qty: entered,
        user: userName,
        user_id: userId,
        session_id: webStockState.sessionId,
        updated_at: now,
        expires_at: now + WEB_STOCK_RESERVATION_TTL_MS,
      };
      return cleaned;
    });

    if (seq !== webStockState.reserveSeq) return { success: !insufficient };

    if (insufficient) {
      webStockState.myReservedQty = 0;
      webStockState.otherReservedQty = otherQty;
      webStockState.otherReservedLabel = otherLabel;
      try { await sessionRef.onDisconnect().cancel(); } catch (_) {}
      updateWebStockPreviewUI();
      return {
        success: false,
        errorMessage: otherQty > 0
          ? `Only ${availForMe} available (${otherQty} reserved by ${otherLabel})`
          : `Only ${availForMe} available in stock`,
      };
    }

    if (tx.committed) {
      webStockState.myReservedQty = entered;
      webStockState.hasReservedInSession = true;
      try { await sessionRef.onDisconnect().remove(); } catch (_) {}
      updateWebStockPreviewUI();
      return { success: true };
    }
  } catch (err) {
    console.warn("Web stock reservation notice:", err);
  }
  return { success: true };
}

async function releaseWebStockReservation(itemKey, sessionId) {
  if (!itemKey || !sessionId) return;
  try {
    if (firebaseDb) {
      const ref = firebaseDb.ref(`vijaya_holding/stock_reservations/${itemKey}/${sessionId}`);
      try { await ref.onDisconnect().cancel(); } catch (_) {}
      await ref.remove();
      return;
    }
  } catch (_) {}
  try {
    await rtdbFetch(`/vijaya_holding/stock_reservations/${itemKey}/${sessionId}.json`, {
      method: 'DELETE',
    });
  } catch (_) {}
}

async function openWebStockConfirmModal() {
  if (webStockState.isSubmitting) return;
  if (!canCurrentUserStockInOut()) {
    showToast("Permission denied: Only Admin or Stock Manager can perform Stock IN / OUT.", "error");
    return;
  }

  const userName = getAuthenticatedUserName();
  const enteredQty = getWebStockEnteredQty();
  const availForMe = getWebStockAvailableForMe();
  if (enteredQty <= 0 || (!webStockState.isStockIn && enteredQty > availForMe)) return;

  // Ensure Stock OUT reservation is firmly held before confirming
  if (!webStockState.isStockIn && webStockState.myReservedQty !== enteredQty) {
    const resCheck = await syncWebStockReservationNow();
    if (resCheck && !resCheck.success) {
      showToast(resCheck.errorMessage || "Insufficient available stock", "error");
      return;
    }
  }

  const isStockIn = webStockState.isStockIn;
  const reasonRaw = (document.getElementById('webStockReasonInput')?.value || '').trim();
  const finalReason = reasonRaw || (isStockIn ? 'Stock Received (IN)' : 'Stock Issued (OUT)');
  const finalLocation = (document.getElementById('webStockLocationInput')?.value || '').trim();
  const dbAfter = isStockIn ? (webStockState.liveDbQty + enteredQty) : (webStockState.liveDbQty - enteredQty);

  const iconBox = document.getElementById('webStockConfirmIconBox');
  const titleEl = document.getElementById('webStockConfirmTitle');
  const itemNameEl = document.getElementById('webStockConfirmItemName');
  const sumBox = document.getElementById('webStockConfirmSummaryBox');
  const actionEl = document.getElementById('webStockConfirmActionText');
  const changeEl = document.getElementById('webStockConfirmChangeText');
  const userEl = document.getElementById('webStockConfirmUserText');
  const reasonEl = document.getElementById('webStockConfirmReasonText');
  const locRow = document.getElementById('webStockConfirmLocationRow');
  const locEl = document.getElementById('webStockConfirmLocationText');
  const confirmBtn = document.getElementById('webStockConfirmBtn');

  if (iconBox) {
    iconBox.className = `w-9 h-9 rounded-xl flex items-center justify-center shrink-0 ${
      isStockIn ? 'bg-emerald-50 text-emerald-700' : 'bg-red-50 text-red-700'
    }`;
    iconBox.innerHTML = `<i data-lucide="${isStockIn ? 'arrow-down' : 'arrow-up'}" class="w-4 h-4"></i>`;
  }
  if (titleEl) titleEl.textContent = isStockIn ? 'Confirm Stock IN' : 'Confirm Stock OUT';
  if (itemNameEl) itemNameEl.textContent = String(webStockState.item?.item_name || 'Item');
  if (sumBox) {
    sumBox.className = `rounded-xl p-3 border space-y-2 ${
      isStockIn ? 'bg-emerald-50 border-emerald-200' : 'bg-red-50 border-red-200'
    }`;
  }
  if (actionEl) {
    actionEl.textContent = isStockIn ? `STOCK IN (+${enteredQty})` : `STOCK OUT (-${enteredQty})`;
    actionEl.className = `font-extrabold ${isStockIn ? 'text-emerald-700' : 'text-red-700'}`;
  }
  if (changeEl) changeEl.textContent = `${webStockState.liveDbQty}  ➔  ${dbAfter}`;
  if (userEl) userEl.textContent = userName;
  if (reasonEl) reasonEl.textContent = finalReason;
  if (locRow && locEl) {
    if (finalLocation) {
      locRow.classList.remove('hidden');
      locEl.textContent = finalLocation;
    } else {
      locRow.classList.add('hidden');
    }
  }
  if (confirmBtn) {
    confirmBtn.disabled = false;
    confirmBtn.textContent = 'Confirm';
    confirmBtn.className = `px-5 py-2 rounded-xl text-xs font-extrabold text-white shadow-xs transition-colors cursor-pointer ${
      isStockIn ? 'bg-emerald-600 hover:bg-emerald-700' : 'bg-red-600 hover:bg-red-700'
    }`;
  }

  switchEditModalView('confirm');
  const confirmView = document.getElementById('webStockConfirmView');
  if (confirmView) confirmView.scrollTop = 0;
}

function closeWebStockConfirmModal() {
  if (webStockState.isSubmitting) return;
  switchEditModalView('stock');
}

async function executeWebStockMovement() {
  if (webStockState.isSubmitting || !webStockState.itemKey) return;
  if (!canCurrentUserStockInOut()) {
    showToast("Permission denied: Only Admin or Stock Manager can perform Stock IN / OUT.", "error");
    return;
  }

  const userName = getAuthenticatedUserName();
  const userId = getAuthenticatedUserId();
  const enteredQty = getWebStockEnteredQty();
  if (!userName || enteredQty <= 0) return;

  const isStockIn = webStockState.isStockIn;
  const key = webStockState.itemKey;
  const item = webStockState.item || {};
  const itemName = String(item.item_name || item.itemName || 'Item').trim();
  const sku = String(item.numeric_sku || item.sku || item.item_code || '').trim();
  const category = String(item.category || '').trim();
  const model = String(item.model || '').trim();
  const reasonRaw = (document.getElementById('webStockReasonInput')?.value || '').trim();
  const finalReason = reasonRaw || (isStockIn ? 'Stock Received (IN)' : 'Stock Issued (OUT)');
  const finalLocation = (document.getElementById('webStockLocationInput')?.value || '').trim();

  webStockState.isSubmitting = true;
  const confirmBtn = document.getElementById('webStockConfirmBtn');
  const cancelBtn = document.getElementById('webStockConfirmCancelBtn');
  const backBtn = document.getElementById('webStockConfirmBackBtn');
  if (confirmBtn) {
    confirmBtn.disabled = true;
    confirmBtn.textContent = 'Updating...';
  }
  if (cancelBtn) cancelBtn.disabled = true;
  if (backBtn) backBtn.disabled = true;
  updateWebStockPreviewUI();

  const activePath = window.currentDbPath || 'vijaya_holding/items';
  let prevQty = webStockState.liveDbQty;
  let newQty = prevQty;
  let abortMsg = '';
  let committed = false;

  // Read other users' active reservations before deducting Stock OUT
  let otherReserved = { otherReservedQty: 0, reservedByLabel: '' };
  if (!isStockIn && firebaseDb) {
    try {
      const rSnap = await firebaseDb.ref(`vijaya_holding/stock_reservations/${key}`).once('value');
      otherReserved = parseWebItemReservations(rSnap.val(), webStockState.sessionId);
    } catch (_) {}
  }

  try {
    if (firebaseDb) {
      const itemRef = firebaseDb.ref(`${activePath}/${key}`);
      const txResult = await itemRef.transaction((currentData) => {
        abortMsg = '';
        if (currentData === null) return currentData;
        if (typeof currentData !== 'object') {
          abortMsg = 'Unexpected item data format';
          return;
        }
        const curQty = parseInt(String(currentData.quantity ?? currentData.itemQuantity ?? '0').trim(), 10) || 0;
        if (!isStockIn) {
          const avail = Math.max(0, curQty - otherReserved.otherReservedQty);
          if (enteredQty > avail) {
            prevQty = curQty;
            abortMsg = otherReserved.otherReservedQty > 0
              ? `Insufficient stock (available: ${avail}, ${otherReserved.otherReservedQty} reserved by ${otherReserved.reservedByLabel})`
              : `Insufficient stock (available: ${curQty}, requested: ${enteredQty})`;
            return;
          }
        }
        const nextQ = isStockIn ? (curQty + enteredQty) : (curQty - enteredQty);
        prevQty = curQty;
        newQty = nextQ;
        const nowMs = Date.now();
        return {
          ...currentData,
          quantity: String(nextQ),
          itemQuantity: nextQ,
          updated_at: nowMs,
          updated_by: userName,
          updated_by_uid: userId,
        };
      });
      committed = Boolean(txResult && txResult.committed);
    } else {
      // REST fallback
      const getRes = await rtdbFetch(`/${activePath}/${key}.json`);
      const curData = getRes.ok ? await getRes.json() : null;
      if (!curData || typeof curData !== 'object') {
        abortMsg = 'Item not found in database';
      } else {
        const curQty = parseInt(String(curData.quantity ?? curData.itemQuantity ?? '0').trim(), 10) || 0;
        if (!isStockIn && enteredQty > curQty) {
          abortMsg = `Insufficient stock (available: ${curQty}, requested: ${enteredQty})`;
        } else {
          prevQty = curQty;
          newQty = isStockIn ? (curQty + enteredQty) : (curQty - enteredQty);
          const nowMs = Date.now();
          const patchBody = {
            quantity: String(newQty),
            itemQuantity: newQty,
            updated_at: nowMs,
            updated_by: userName,
            updated_by_uid: userId,
          };
          const patchRes = await rtdbFetch(`/${activePath}/${key}.json`, {
            method: 'PATCH',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(patchBody),
          });
          committed = patchRes.ok;
          if (!committed) abortMsg = `Failed to update stock (HTTP ${patchRes.status})`;
        }
      }
    }
  } catch (err) {
    abortMsg = `Stock update failed: ${err.message || err}`;
  }

  if (!committed) {
    webStockState.isSubmitting = false;
    if (confirmBtn) {
      confirmBtn.disabled = false;
      confirmBtn.textContent = 'Confirm Update';
    }
    if (cancelBtn) cancelBtn.disabled = false;
    if (backBtn) backBtn.disabled = false;
    updateWebStockPreviewUI();
    showToast(abortMsg || "Could not update stock. Please try again.", "error");
    return;
  }

  // Release our reservation immediately after DB commit
  webStockState.reservationCommitted = true;
  webStockState.myReservedQty = 0;
  if (!isStockIn && webStockState.sessionId) {
    await releaseWebStockReservation(key, webStockState.sessionId);
  }

  // Log movement to both stock_logs and activity_logs with authenticated user
  await logWebStockChange({
    itemKey: key,
    itemName: itemName,
    sku: sku,
    previousQty: prevQty,
    newQty: newQty,
    category: category,
    model: model,
    location: finalLocation,
    reason: finalReason,
    user: userName,
    userId: userId,
  });

  // Update local catalog state, Edit modal read-only qty field, and Daily Log
  const idx = allItems.findIndex((it) => it._key === key);
  if (idx !== -1) {
    allItems[idx] = {
      ...allItems[idx],
      quantity: String(newQty),
      itemQuantity: newQty,
      updated_at: Date.now(),
      updated_by: userName,
      updated_by_uid: userId,
    };
    safeCacheItems(allItems);
  }

  const editQtyEl = document.getElementById('editQuantity');
  if (editQtyEl && document.getElementById('editItemKey')?.value === key) {
    editQtyEl.value = String(newQty);
  }
  applyFilters(false);
  computeActivityData();
  if (currentMainTab === 'activity') renderActivityView();

  webStockState.isSubmitting = false;
  if (cancelBtn) cancelBtn.disabled = false;
  if (backBtn) backBtn.disabled = false;
  detachWebStockModalListeners(false);
  switchEditModalView('edit');

  showToast(
    isStockIn
      ? `${itemName}: ${prevQty} ➔ ${newQty} (+${enteredQty} IN by ${userName})`
      : `${itemName}: ${prevQty} ➔ ${newQty} (-${enteredQty} OUT by ${userName})`,
    "success"
  );
}

// Handle responsive pagination on device rotation / resize
window.addEventListener('resize', () => {
  if (filteredItems.length > 0) {
    const pageInfo = getCurrentPageItems();
    renderPagination(pageInfo.start, pageInfo.end, pageInfo.total, pageInfo.totalPages);
  }
});

// --------------------------------------------------------------------------
// INITIALIZATION ON PAGE LOAD
// --------------------------------------------------------------------------
document.addEventListener('DOMContentLoaded', () => {
  const psSelect = document.getElementById('pageSizeSelect');
  if (psSelect) psSelect.value = String(pageSize);
  checkAuthOnLoad();
});
