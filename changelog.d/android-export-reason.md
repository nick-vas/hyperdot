Fixed: a failed export says why in `error.message` (a wrong keystore password, a missing Android SDK package) instead of only its
exit code, and an Android preset exported unsigned (`package/signed=false`) is a warning (#577).
