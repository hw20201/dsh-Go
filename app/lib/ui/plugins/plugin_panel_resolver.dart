import 'package:dsh_client/dsh_client.dart';

/// Resolved web panel target for a Cordis plugin.
class PluginWebPanelTarget {
  const PluginWebPanelTarget({
    required this.pluginId,
    required this.title,
    required this.relativePath,
    required this.isAvailable,
  });

  final String pluginId;
  final String title;

  /// Relative path under the host's baseUri. Empty opens DSH Web root:
  /// the host serves no `/settings` document (404) and settings is a
  /// state-driven panel with no verified deep-link route yet.
  final String relativePath;

  /// Whether the panel can be opened right now (plugin must be running).
  final bool isAvailable;

  /// Resolves [relativePath] safely against [baseUri], preserving any
  /// sub-path prefix on [baseUri].
  Uri resolveUri(Uri baseUri) {
    if (relativePath.isEmpty) return baseUri;
    final normalizedBase = baseUri.path.endsWith('/')
        ? baseUri
        : baseUri.replace(path: '${baseUri.path}/');
    return normalizedBase.resolve(relativePath);
  }
}

/// Determines whether a Cordis plugin exposes a web panel and builds its
/// target inside DSH Web. Centralized so future host metadata (an explicit
/// settings section id / route) plugs in here without touching UI entries.
abstract final class PluginPanelResolver {
  /// Default relative path into DSH Web. Empty = root, because the host
  /// has no verified settings deep-link (see [PluginWebPanelTarget]).
  static const String defaultSettingsPath = '';

  /// Returns a [PluginWebPanelTarget] if the plugin has a client half,
  /// or `null` if it is host-only.
  ///
  /// [settingsSectionId] is optional because a plugin's registered
  /// `settings.section` id (e.g. `smart-compaction`) may differ from
  /// `plugin.pluginId` (e.g. `dsh-smart-compaction`). It is only used
  /// once the host is verified to honour a `?section=` deep-link.
  static PluginWebPanelTarget? resolve(
    CordisPlugin plugin, {
    String? settingsSectionId,
  }) {
    final hasClient = plugin.shown?.hasClientHalf ?? plugin.hasInterface;
    if (!hasClient) return null;
    return PluginWebPanelTarget(
      pluginId: plugin.pluginId,
      title: plugin.name,
      relativePath: defaultSettingsPath,
      isAvailable: plugin.running,
    );
  }
}
