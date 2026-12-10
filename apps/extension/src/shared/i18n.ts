export interface ExtStrings {
  appName: string;
  tagline: string;
  footer: string;
  tabVault: string;
  tabGenerator: string;
  tabSettings: string;
  unlockTitle: string;
  masterPassword: string;
  confirmPassword: string;
  unlockBtn: string;
  createVaultTitle: string;
  createVaultBtn: string;
  restoreDriveBtn: string;
  wrongPassword: string;
  passwordTooShort: string;
  passwordMismatch: string;
  warningNoReset: string;
  recoveryKeyTitle: string;
  recoveryKeySaved: string;
  continueBtn: string;
  searchPlaceholder: string;
  matchingThisSite: string;
  allLogins: string;
  fillBtn: string;
  copyBtn: string;
  copiedNotice: string;
  lockBtn: string;
  emptyVault: string;
  noMatches: string;
  savePromptTitle: string;
  saveBtn: string;
  dismissBtn: string;
  addLoginTitle: string;
  titleLabel: string;
  usernameLabel: string;
  passwordLabel: string;
  urlLabel: string;
  modePassword: string;
  modePassphrase: string;
  lengthLabel: string;
  wordsLabel: string;
  uppercase: string;
  lowercase: string;
  numbers: string;
  symbols: string;
  avoidAmbiguous: string;
  regenerate: string;
  syncSection: string;
  signInGoogle: string;
  syncNow: string;
  signOut: string;
  localOnly: string;
  synced: string;
  syncing: string;
  offline: string;
  syncError: string;
  autoLockLabel: string;
  themeLabel: string;
  languageLabel: string;
  exportVaultJson: string;
  importVaultJson: string;
  importVaultPlaceholder: string;
  vaultImportedNotice: string;
  invalidVaultJson: string;
  oauthClientIdLabel: string;
  saveClientIdBtn: string;
  strengthLabels: [string, string, string, string, string];
}

export const STRINGS: Record<'en' | 'bn', ExtStrings> = {
  en: {
    appName: 'Talachabi',
    tagline: 'Your passwords. Only yours.',
    footer: 'Zero-knowledge, XChaCha20-Poly1305, Argon2id, open source.',
    tabVault: 'Vault',
    tabGenerator: 'Generator',
    tabSettings: 'Settings',
    unlockTitle: 'Unlock vault',
    masterPassword: 'Master password',
    confirmPassword: 'Confirm master password',
    unlockBtn: 'Unlock',
    createVaultTitle: 'Create your vault',
    createVaultBtn: 'Create vault',
    restoreDriveBtn: 'Restore from Google Drive',
    wrongPassword: 'Incorrect master password.',
    passwordTooShort: 'At least 10 characters required.',
    passwordMismatch: 'Passwords do not match.',
    warningNoReset: 'We cannot reset your master password.',
    recoveryKeyTitle: 'Save your Recovery Key (shown once)',
    recoveryKeySaved: 'I saved my Recovery Key safely offline.',
    continueBtn: 'Continue',
    searchPlaceholder: 'Search logins, URLs...',
    matchingThisSite: 'Matching this site',
    allLogins: 'All logins',
    fillBtn: 'Fill',
    copyBtn: 'Copy',
    copiedNotice: 'Copied! Clears automatically.',
    lockBtn: 'Lock',
    emptyVault: 'Your vault is empty.',
    noMatches: 'No matching logins.',
    savePromptTitle: 'Save new login?',
    saveBtn: 'Save',
    dismissBtn: 'Dismiss',
    addLoginTitle: 'Add login',
    titleLabel: 'Title',
    usernameLabel: 'Username',
    passwordLabel: 'Password',
    urlLabel: 'Website URL',
    modePassword: 'Password',
    modePassphrase: 'Passphrase',
    lengthLabel: 'Length',
    wordsLabel: 'Words',
    uppercase: 'Uppercase (A-Z)',
    lowercase: 'Lowercase (a-z)',
    numbers: 'Numbers (0-9)',
    symbols: 'Symbols (!@#)',
    avoidAmbiguous: 'Avoid ambiguous (0OIl1)',
    regenerate: 'Regenerate',
    syncSection: 'Google Drive Sync',
    signInGoogle: 'Sign in with Google',
    syncNow: 'Sync now',
    signOut: 'Sign out',
    localOnly: 'Local-only mode',
    synced: 'Synced',
    syncing: 'Syncing...',
    offline: 'Offline',
    syncError: 'Sync error',
    autoLockLabel: 'Auto-lock (minutes)',
    themeLabel: 'Theme',
    languageLabel: 'Language',
    exportVaultJson: 'Copy encrypted vault JSON',
    importVaultJson: 'Restore encrypted vault JSON',
    importVaultPlaceholder: 'Paste talachabi-vault.json here...',
    vaultImportedNotice: 'Encrypted vault loaded. Enter your master password.',
    invalidVaultJson: 'Invalid talachabi-vault.json format.',
    oauthClientIdLabel: 'Google OAuth Client ID (for Edge/Brave/Unpacked)',
    saveClientIdBtn: 'Save Client ID',
    strengthLabels: ['Very weak', 'Weak', 'Fair', 'Strong', 'Very strong'],
  },
  bn: {
    appName: 'তালাচাবি',
    tagline: 'আপনার পাসওয়ার্ড, শুধু আপনার।',
    footer: 'জিরো-নলেজ, XChaCha20-Poly1305, Argon2id, ওপেন সোর্স।',
    tabVault: 'ভল্ট',
    tabGenerator: 'জেনারেটর',
    tabSettings: 'সেটিংস',
    unlockTitle: 'ভল্ট আনলক করুন',
    masterPassword: 'মাস্টার পাসওয়ার্ড',
    confirmPassword: 'মাস্টার পাসওয়ার্ড নিশ্চিত করুন',
    unlockBtn: 'আনলক করুন',
    createVaultTitle: 'নতুন ভল্ট তৈরি করুন',
    createVaultBtn: 'ভল্ট তৈরি করুন',
    restoreDriveBtn: 'গুগল ড্রাইভ থেকে উদ্ধার করুন',
    wrongPassword: 'মাস্টার পাসওয়ার্ড সঠিক নয়।',
    passwordTooShort: 'কমপক্ষে ১০ অক্ষরের হতে হবে।',
    passwordMismatch: 'দুটি পাসওয়ার্ড মেলেনি।',
    warningNoReset: 'আমরা আপনার মাস্টার পাসওয়ার্ড রিসেট করতে পারব না।',
    recoveryKeyTitle: 'রিকভারি কী সংরক্ষণ করুন (শুধু একবার দেখানো হবে)',
    recoveryKeySaved: 'আমি রিকভারি কী নিরাপদে সংরক্ষণ করেছি।',
    continueBtn: 'এগিয়ে যান',
    searchPlaceholder: 'শিরোনাম বা ওয়েবসাইট খুঁজুন...',
    matchingThisSite: 'এই ওয়েবসাইটের লগইন',
    allLogins: 'সব লগইন',
    fillBtn: 'পূরণ করুন',
    copyBtn: 'কপি',
    copiedNotice: 'কপি হয়েছে! স্বয়ংক্রিয়ভাবে মুছে যাবে।',
    lockBtn: 'লক',
    emptyVault: 'আপনার ভল্ট এখনো খালি।',
    noMatches: 'কোনো লগইন পাওয়া যায়নি।',
    savePromptTitle: 'নতুন লগইন সংরক্ষণ করবেন?',
    saveBtn: 'সংরক্ষণ করুন',
    dismissBtn: 'বাতিল',
    addLoginTitle: 'নতুন লগইন',
    titleLabel: 'শিরোনাম',
    usernameLabel: 'ইউজারনেম',
    passwordLabel: 'পাসওয়ার্ড',
    urlLabel: 'ওয়েবসাইট',
    modePassword: 'পাসওয়ার্ড',
    modePassphrase: 'পাসফ্রেজ',
    lengthLabel: 'দৈর্ঘ্য',
    wordsLabel: 'শব্দ সংখ্যা',
    uppercase: 'বড় হাতের অক্ষর (A-Z)',
    lowercase: 'ছোট হাতের অক্ষর (a-z)',
    numbers: 'সংখ্যা (0-9)',
    symbols: 'প্রতীক (!@#)',
    avoidAmbiguous: 'দ্বিধাজনক অক্ষর বাদ দিন (0OIl1)',
    regenerate: 'নতুন তৈরি করুন',
    syncSection: 'গুগল ড্রাইভ সিঙ্ক',
    signInGoogle: 'গুগল দিয়ে সাইন ইন করুন',
    syncNow: 'এখনই সিঙ্ক করুন',
    signOut: 'সাইন আউট',
    localOnly: 'শুধু লোকাল মোড',
    synced: 'সিঙ্ক সম্পন্ন',
    syncing: 'সিঙ্ক হচ্ছে...',
    offline: 'অফলাইন',
    syncError: 'সিঙ্ক ব্যর্থ',
    autoLockLabel: 'অটো-লক (মিনিট)',
    themeLabel: 'থিম',
    languageLabel: 'ভাষা',
    exportVaultJson: 'এনক্রিপ্টেড ভল্ট JSON কপি করুন',
    importVaultJson: 'এনক্রিপ্টেড ভল্ট JSON রিস্টোর করুন',
    importVaultPlaceholder: 'এখানে talachabi-vault.json পেস্ট করুন...',
    vaultImportedNotice: 'এনক্রিপ্টেড ভল্ট লোড হয়েছে। আনলক করতে মাস্টার পাসওয়ার্ড দিন।',
    invalidVaultJson: 'সঠিক talachabi-vault.json ফরম্যাট নয়।',
    oauthClientIdLabel: 'Google OAuth Client ID (Edge/Brave/Unpacked)',
    saveClientIdBtn: 'Client ID সংরক্ষণ করুন',
    strengthLabels: [
      'খুবই দুর্বল',
      'দুর্বল',
      'মোটামুটি',
      'শক্তিশালী',
      'অত্যন্ত শক্তিশালী',
    ],
  },
};
