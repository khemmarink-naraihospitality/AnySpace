//! AnySpace's own server (open-source rustdesk-server: hbbs and hbbr), built into the app.
//!
//! RustDesk's public server refuses sessions unless the controlling side signs in to a RustDesk
//! account, and RustDesk says it is for demonstration and testing only. Narai Hospitality Group
//! runs its own. Put its address and its public key here and rebuild:
//!   HOST: the server's name or IP, without a port (hbbs listens on 21116, hbbr on 21117)
//!   KEY:  the contents of id_ed25519.pub in the server's data folder (public, not a secret)
//! Empty HOST keeps RustDesk's public server. The values go into OVERWRITE_SETTINGS, which wins
//! over anything set in the app's own Settings, so every install uses this server.
pub const HOST: &str = "";
pub const KEY: &str = "";
