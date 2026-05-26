// BookHive Common Application Logic

// Configuration Constants
const SUPABASE_URL = "https://vnqkkhjftoayfwqilaxg.supabase.co";
const SUPABASE_ANON_KEY = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZucWtraGpmdG9heWZ3cWlsYXhnIiwicm9sZSI6ImFub24iLCJpYXQiOjE3Nzc0NTI4NDMsImV4cCI6MjA5MzAyODg0M30.Md7lo_-WMr_XWddtJJcqgMqRFBqqjNvO8jWHjmBnWvs";
const PAYCHANGU_PUBLIC_KEY = "pub-live-Bw2q0aHRVXfhpyLcbQkivbI0tmouqbiJ";
const OWNER_WHATSAPP = "+265887942211";
const OWNER_EMAIL = "kambirinyawellington@gmail.com";

// Initialize Supabase Client
let supabase;
if (window.supabase) {
  supabase = window.supabase.createClient(SUPABASE_URL, SUPABASE_ANON_KEY);
} else {
  console.error("Supabase script CDN not loaded!");
}

// Check current user session and return user + profile data
async function getCurrentUser() {
  if (!supabase) return null;
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error || !user) return null;

  // Fetch corresponding profile
  const { data: profile, error: profileError } = await supabase
    .from('profiles')
    .select('*')
    .eq('id', user.id)
    .single();

  if (profileError) {
    console.error("Error fetching user profile:", profileError);
    return { user, profile: null };
  }

  return { user, profile };
}

// Log out the user
async function logoutUser() {
  if (!supabase) return;
  const { error } = await supabase.auth.signOut();
  if (error) {
    console.error("Logout error:", error);
    alert("Failed to logout: " + error.message);
  } else {
    // Redirect to home page
    window.location.href = "index.html";
  }
}

// Dynamic Header & Footer Injection
function renderHeaderFooter(activePage = '') {
  // Inject Header
  const headerEl = document.querySelector('header');
  if (headerEl) {
    getCurrentUser().then(sessionData => {
      let navMenuHtml = `
        <li><a href="index.html" class="nav-link ${activePage === 'home' ? 'active' : ''}">Store</a></li>
      `;

      if (sessionData) {
        const { profile } = sessionData;
        const role = profile ? profile.role : 'buyer';
        
        navMenuHtml += `
          <li><a href="dashboard.html" class="nav-link ${activePage === 'dashboard' ? 'active' : ''}">Dashboard ${role === 'seller' ? '<span class="seller-badge-indicator"><i class="ti ti-briefcase"></i> Seller</span>' : ''}</a></li>
          <li><button onclick="logoutUser()" class="btn btn-secondary btn-text" style="display: flex; align-items: center; gap: 4px;"><i class="ti ti-logout"></i> Logout</button></li>
        `;
      } else {
        navMenuHtml += `
          <li><a href="auth.html" class="btn btn-secondary">Sign In</a></li>
          <li><a href="auth.html?mode=signup&role=seller" class="btn btn-primary">Become a Seller</a></li>
        `;
      }

      headerEl.innerHTML = `
        <div class="container nav-container">
          <a href="index.html" class="logo">
            <i class="ti ti-hive"></i> Book<span class="logo-accent">Hive</span>
          </a>
          <nav>
            <ul class="nav-menu">
              ${navMenuHtml}
            </ul>
          </nav>
        </div>
      `;
    });
  }

  // Inject Footer
  const footerEl = document.querySelector('footer');
  if (footerEl) {
    footerEl.innerHTML = `
      <div class="container footer-content">
        <div>
          <p>&copy; ${new Date().getFullYear()} BookHive. All rights reserved.</p>
          <p style="font-size: 12px; margin-top: 4px; color: var(--color-text-secondary);">
            Owner Contact: <a href="mailto:${OWNER_EMAIL}" style="color: var(--color-primary);">${OWNER_EMAIL}</a> | 
            WhatsApp: <a href="https://wa.me/${OWNER_WHATSAPP.replace('+', '')}" target="_blank" style="color: var(--color-primary);">${OWNER_WHATSAPP}</a>
          </p>
        </div>
        <div style="display: flex; gap: 16px;">
          <a href="index.html" class="nav-link">Home</a>
          <a href="dashboard.html" class="nav-link">Dashboard</a>
          <a href="https://wa.me/${OWNER_WHATSAPP.replace('+', '')}" target="_blank" class="nav-link" style="display: flex; align-items: center; gap: 4px;">
            <i class="ti ti-brand-whatsapp"></i> Chat Support
          </a>
        </div>
      </div>
    `;
  }
}

// Helper to format currency in MWK
function formatMWK(amount) {
  return new Intl.NumberFormat('en-MW', {
    style: 'currency',
    currency: 'MWK',
    minimumFractionDigits: 0
  }).format(amount);
}
