/// True in personal remote-only slim builds (`--dart-define=DSH_SLIM=true`).
const bool kSlimBuild = bool.fromEnvironment('DSH_SLIM');

/// `SettingsPageId.name` values hidden in slim builds (filtered from settings search).
const Set<String> slimHiddenSettingsPageNames = {
  'engine',
  'pets',
  'phone',
  'systemActions',
};

/// `FeatureItem.id` values hidden in slim builds (filtered from feature catalog & search).
const Set<String> slimHiddenFeatureIds = {
  'companion',
  'tavern',
  'local-runtime',
  'pets',
  'phone',
  'system-actions',
  'forum',
  'community',
  'ds-bot',
};

/// `dshgo://open/<id>` targets disabled in slim builds.
const Set<String> slimHiddenPageLinkIds = {
  'companion',
  'tavern',
  'pets',
  'phone',
  'system-actions',
  'forum',
  'community',
  'ds-bot',
};
