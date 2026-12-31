import 'dart:convert';
import 'dart:io';

import 'package:dionysos/data/font.dart';
import 'package:dionysos/data/library/library_query.dart';
import 'package:dionysos/data/rating.dart';
import 'package:dionysos/data/search_profile.dart';
import 'package:dionysos/data/settings/binding.dart';
import 'package:dionysos/data/settings/settings.dart';
import 'package:dionysos/data/text_replacement.dart';
import 'package:dionysos/service/preference.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/service.dart';
import 'package:flutter/services.dart';
import 'package:pub_semver/pub_semver.dart';

final preferenceCollection = SettingCollection<dynamic, PreferenceMetaData>();

abstract class PreferenceMetaData<T> extends SettingMetaData<T> {
  final String id;
  const PreferenceMetaData(this.id);

  @override
  T initValue(T t) {
    final prefs = locate<PreferenceService>();
    try {
      final value = prefs.getString(id);
      if (value == null) return t;
      return parse(value) ?? t;
    } catch (e, stack) {
      logger.e('Error loading preference', error: e, stackTrace: stack);
      prefs.remove(id);
    }
    return t;
  }

  @override
  void onChange(T t) {
    final prefs = locate<PreferenceService>();
    try {
      prefs.setString(id, stringify(t));
    } catch (e, stack) {
      logger.e('Error saving preference $this', error: e, stackTrace: stack);
      prefs.remove(id);
    }
    super.onChange(t);
  }

  String stringify(T value);
  T? parse(String value);
}

class PreferenceBoolMetaData extends PreferenceMetaData<bool> {
  const PreferenceBoolMetaData(super.id);

  @override
  bool? parse(String value) => switch (value.toLowerCase()) {
    'true' => true,
    'false' => false,
    _ => null,
  };

  @override
  String stringify(bool value) => value ? 'true' : 'false';
}

class PreferenceIntMetaData extends PreferenceMetaData<int> {
  const PreferenceIntMetaData(super.id);

  @override
  int? parse(String value) => int.tryParse(value);

  @override
  String stringify(int value) => value.toString();
}

class PreferenceDoubleMetaData extends PreferenceMetaData<double> {
  const PreferenceDoubleMetaData(super.id);

  @override
  double? parse(String value) => double.tryParse(value);

  @override
  String stringify(double value) => value.toString();
}

class PreferenceStringMetaData extends PreferenceMetaData<String> {
  const PreferenceStringMetaData(super.id);

  @override
  String? parse(String value) => value;

  @override
  String stringify(String value) => value;
}

class PreferenceFontMetaData extends PreferenceMetaData<Font> {
  const PreferenceFontMetaData(super.id);

  @override
  Font? parse(String value) {
    final map = json.decode(value) as Map<String, dynamic>;
    if (map.isEmpty) return null;
    return Font.fromJson(map);
  }

  @override
  String stringify(Font value) => json.encode(value.toJson());
}

class PreferenceEnumMetaData<T extends Enum> extends PreferenceMetaData<T>
    implements EnumMetaData<T> {
  final List<T> enumvalues;
  final Map<T, String>? labels;
  const PreferenceEnumMetaData(super.id, this.enumvalues, {this.labels});

  @override
  T? parse(String value) =>
      enumvalues.where((e) => e.name == value).firstOrNull;

  @override
  String stringify(T value) => value.name;

  @override
  List<EnumValue<T>> get values =>
      enumvalues.map((e) => EnumValue(getLabel(e), e)).toList();

  @override
  String getLabel(T value) {
    return labels?[value] ?? value.name;
  }
}

class PreferenceDirectoryMetaData extends PreferenceMetaData<Directory?> {
  const PreferenceDirectoryMetaData(super.id);

  @override
  Directory? parse(String value) => value == '' ? null : Directory(value);

  @override
  String stringify(Directory? value) => value?.absolute.path ?? '';
}

class VersionMetaData extends PreferenceMetaData<Version> {
  const VersionMetaData(super.id);

  @override
  Version parse(String value) => Version.parse(value);

  @override
  String stringify(Version value) => value.canonicalizedVersion;
}

class StringListMetaData extends PreferenceMetaData<List<String>> {
  const StringListMetaData(super.id);

  @override
  List<String> parse(String value) =>
      (json.decode(value) as List<dynamic>).cast<String>();

  @override
  String stringify(List<String> value) => json.encode(value);
}

class PreferenceBindingListMetaData
    extends PreferenceMetaData<List<InputBinding>> {
  const PreferenceBindingListMetaData(super.id);

  @override
  List<InputBinding>? parse(String value) =>
      (json.decode(value) as List<dynamic>)
          .map((e) => InputBinding.fromJson(e as Map<String, dynamic>))
          .toList();

  @override
  String stringify(List<InputBinding> value) =>
      json.encode(value.map((b) => b.toJson()).toList());
}

class PreferenceReplaceListMetaData
    extends PreferenceMetaData<List<TextReplacement>> {
  const PreferenceReplaceListMetaData(super.id);

  @override
  List<TextReplacement>? parse(String value) =>
      (json.decode(value) as List<dynamic>)
          .map((e) => TextReplacement.fromJson(e as Map<String, dynamic>))
          .toList();

  @override
  String stringify(List<TextReplacement> value) =>
      json.encode(value.map((r) => r.toJson()).toList());
}

class PreferenceSearchProfileListMetaData
    extends PreferenceMetaData<List<SearchProfile>> {
  const PreferenceSearchProfileListMetaData(super.id);

  @override
  List<SearchProfile>? parse(String value) =>
      (json.decode(value) as List<dynamic>)
          .map((e) => SearchProfile.fromJson(e as Map<String, dynamic>))
          .toList();

  @override
  String stringify(List<SearchProfile> value) =>
      json.encode(value.map((p) => p.toJson()).toList());
}

class PreferenceSearchSettingsMetaData
    extends PreferenceMetaData<SearchSettings> {
  const PreferenceSearchSettingsMetaData(super.id);

  @override
  SearchSettings? parse(String value) =>
      searchSettingsFromJson(json.decode(value));

  @override
  String stringify(SearchSettings value) =>
      json.encode(searchSettingsToJson(value));
}

enum ReaderMode {
  paginated,
  infinite,
  pagedLeftToRight,
  pagedRightToLeft,
  pagedTopToBottom;

  bool get isPaged => switch (this) {
    paginated || infinite => false,
    pagedLeftToRight || pagedRightToLeft || pagedTopToBottom => true,
  };
}

PreferenceEnumMetaData<ReaderMode> _readerModeMetaData(String id) =>
    PreferenceEnumMetaData(
      id,
      ReaderMode.values,
      labels: const {
        ReaderMode.paginated: 'Scroll by chapter',
        ReaderMode.infinite: 'Infinite scroll',
        ReaderMode.pagedLeftToRight: 'Pages, left to right',
        ReaderMode.pagedRightToLeft: 'Pages, right to left',
        ReaderMode.pagedTopToBottom: 'Pages, top to bottom',
      },
    );

enum ReaderPanelTab { contents, notes, display, sound }

enum ReaderDockStyle { edge, floating }

enum ReaderDockInfo {
  position,
  chapterName,
  sessionTime,
  clock,
  sessionChapters,
  battery,
  none,
}

PreferenceEnumMetaData<ReaderDockInfo> _dockInfoMetaData(String id) =>
    PreferenceEnumMetaData(
      id,
      ReaderDockInfo.values,
      labels: const {
        ReaderDockInfo.position: 'Position',
        ReaderDockInfo.chapterName: 'Chapter name',
        ReaderDockInfo.sessionTime: 'Session time',
        ReaderDockInfo.clock: 'Clock',
        ReaderDockInfo.sessionChapters: 'Chapters this session',
        ReaderDockInfo.battery: 'Battery',
        ReaderDockInfo.none: 'Empty',
      },
    );

enum UpdateChannel { stable, beta, nightly }

enum SyncMode { none, file, lan }

enum AppTheme { light, dark }

ChapterAutoSkipSettings chapterSettings(String prefix) =>
    ChapterAutoSkipSettings._(
      intro: Setting(
        false,
        PreferenceBoolMetaData('$prefix.chapters.autoskip.intro'),
      )..addCollection(preferenceCollection),
      outro: Setting(
        false,
        PreferenceBoolMetaData('$prefix.chapters.autoskip.outro'),
      )..addCollection(preferenceCollection),
      recap: Setting(
        false,
        PreferenceBoolMetaData('$prefix.chapters.autoskip.recap'),
      )..addCollection(preferenceCollection),
      filler: Setting(
        false,
        PreferenceBoolMetaData('$prefix.chapters.autoskip.filler'),
      )..addCollection(preferenceCollection),
      preview: Setting(
        false,
        PreferenceBoolMetaData('$prefix.chapters.autoskip.preview'),
      )..addCollection(preferenceCollection),
    );

class ChapterAutoSkipSettings {
  final Setting<bool, PreferenceBoolMetaData> intro;
  final Setting<bool, PreferenceBoolMetaData> outro;
  final Setting<bool, PreferenceBoolMetaData> recap;
  final Setting<bool, PreferenceBoolMetaData> filler;
  final Setting<bool, PreferenceBoolMetaData> preview;

  const ChapterAutoSkipSettings._({
    required this.intro,
    required this.outro,
    required this.recap,
    required this.filler,
    required this.preview,
  });
}

final settings = (
  appearance: (
    theme: Setting(
      AppTheme.light,
      const PreferenceEnumMetaData(
        'appearance.theme',
        AppTheme.values,
        labels: {AppTheme.light: 'Light', AppTheme.dark: 'Dark'},
      ),
    )..addCollection(preferenceCollection),
  ),
  // Defaults skip metered connections and low battery but never wait for a
  // charger: waiting for unmetered Wi-Fi is free, while charging-only would
  // leave a phone on battery permanently out of date.
  background: (
    unmeteredOnly: Setting(
      true,
      const PreferenceBoolMetaData('background.unmeteredonly'),
    )..addCollection(preferenceCollection),
    chargingOnly: Setting(
      false,
      const PreferenceBoolMetaData('background.chargingonly'),
    )..addCollection(preferenceCollection),
    batteryNotLow: Setting(
      true,
      const PreferenceBoolMetaData('background.batterynotlow'),
    )..addCollection(preferenceCollection),
  ),
  autoDownload: (
    entryCovers: Setting(
      true,
      const PreferenceBoolMetaData('autodownload.entrycovers'),
    )..addCollection(preferenceCollection),
    quoteImages: Setting(
      true,
      const PreferenceBoolMetaData('autodownload.quoteimages'),
    )..addCollection(preferenceCollection),
    extensionIcons: Setting(
      true,
      const PreferenceBoolMetaData('autodownload.extensionicons'),
    )..addCollection(preferenceCollection),
  ),
  backup: (
    auto: (
      enabled: Setting(
        false,
        const PreferenceBoolMetaData('backup.auto.enabled'),
      )..addCollection(preferenceCollection),
      // In days, unlike the hour-based intervals of the other periodic jobs.
      interval: Setting(7, const PreferenceIntMetaData('backup.auto.interval'))
        ..addCollection(preferenceCollection),
    ),
    beforeUpdate: Setting(
      true,
      const PreferenceBoolMetaData('backup.beforeupdate'),
    )..addCollection(preferenceCollection),
    keep: Setting(5, const PreferenceIntMetaData('backup.keep'))
      ..addCollection(preferenceCollection),
    path: Setting(
      null as Directory?,
      const PreferenceDirectoryMetaData('backup.path'),
    )..addCollection(preferenceCollection),
  ),
  extension: (
    repositories: Setting(
      <String>[],
      const StringListMetaData('extension.repositories'),
    )..addCollection(preferenceCollection),
    searchProfiles: Setting(
      <SearchProfile>[],
      const PreferenceSearchProfileListMetaData('extension.searchprofiles'),
    )..addCollection(preferenceCollection),
    activeSearchProfile: Setting(
      '',
      const PreferenceStringMetaData('extension.searchprofile.active'),
    )..addCollection(preferenceCollection),
    searchSettings: Setting<SearchSettings, PreferenceSearchSettingsMetaData>(
      const {},
      const PreferenceSearchSettingsMetaData('extension.searchsettings'),
    )..addCollection(preferenceCollection),
    showNsfw: Setting(
      false,
      const PreferenceBoolMetaData('extension.shownsfw'),
    )..addCollection(preferenceCollection),
    autoUpdate: (
      enabled: Setting(
        true,
        const PreferenceBoolMetaData('extension.autoupdate.enabled'),
      )..addCollection(preferenceCollection),
      interval: Setting(
        24,
        const PreferenceIntMetaData('extension.autoupdate.interval'),
      )..addCollection(preferenceCollection),
    ),
  ),
  library: (
    showAllTab: Setting(false, const PreferenceBoolMetaData('library.showall'))
      ..addCollection(preferenceCollection),
    showNoneTab: Setting(true, const PreferenceBoolMetaData('library.shownone'))
      ..addCollection(preferenceCollection),
    sortKey: Setting(
      LibrarySortKey.none,
      const PreferenceEnumMetaData('library.sortkey', LibrarySortKey.values),
    )..addCollection(preferenceCollection),
    sortDescending: Setting(
      false,
      const PreferenceBoolMetaData('library.sortdescending'),
    )..addCollection(preferenceCollection),
    autoRefresh: (
      enabled: Setting(
        true,
        const PreferenceBoolMetaData('library.autorefresh.enabled'),
      )..addCollection(preferenceCollection),
      interval: Setting(
        24,
        const PreferenceIntMetaData('library.autorefresh.interval'),
      )..addCollection(preferenceCollection),
      notify: Setting(
        true,
        const PreferenceBoolMetaData('library.autorefresh.notify'),
      )..addCollection(preferenceCollection),
    ),
    rating: (
      step: Setting(
        RatingStep.tenth,
        const PreferenceEnumMetaData(
          'library.rating.step',
          RatingStep.values,
          labels: {
            RatingStep.half: 'Half stars',
            RatingStep.tenth: 'Tenths',
            RatingStep.free: 'Free',
          },
        ),
      )..addCollection(preferenceCollection),
      tierGap: Setting(
        0.35,
        const PreferenceDoubleMetaData('library.rating.tiergap'),
      )..addCollection(preferenceCollection),
      unratedSort: Setting(
        UnratedSort.title,
        const PreferenceEnumMetaData(
          'library.rating.unratedsort',
          UnratedSort.values,
          labels: {
            UnratedSort.title: 'Title',
            UnratedSort.progress: 'Episodes finished',
            UnratedSort.completion: 'Completion',
            UnratedSort.length: 'Total episodes',
          },
        ),
      )..addCollection(preferenceCollection),
      tierList: (
        showScores: Setting(
          true,
          const PreferenceBoolMetaData('library.rating.tierlist.scores'),
        )..addCollection(preferenceCollection),
        showProgress: Setting(
          true,
          const PreferenceBoolMetaData('library.rating.tierlist.progress'),
        )..addCollection(preferenceCollection),
        showMedium: Setting(
          true,
          const PreferenceBoolMetaData('library.rating.tierlist.medium'),
        )..addCollection(preferenceCollection),
      ),
    ),
  ),
  network: (
    allowInsecureHttps: Setting(
      false,
      const PreferenceBoolMetaData('network.allowinsecurehttps'),
    )..addCollection(preferenceCollection),
  ),
  audioBookSettings: (
    volume: Setting(50.0, const PreferenceDoubleMetaData('audiobook.volume'))
      ..addCollection(preferenceCollection),
    speed: Setting(1.0, const PreferenceDoubleMetaData('audiobook.speed'))
      ..addCollection(preferenceCollection),
    bindings: (
      playPause: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.space)],
        const PreferenceBindingListMetaData('audiobook.bindings.playpause'),
      )..addCollection(preferenceCollection),
      seekForward: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowRight)],
        const PreferenceBindingListMetaData('audiobook.bindings.seekforward'),
      )..addCollection(preferenceCollection),
      seekBackward: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowLeft)],
        const PreferenceBindingListMetaData('audiobook.bindings.seekbackward'),
      )..addCollection(preferenceCollection),
      nextChapter: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.mediaTrackNext)],
        const PreferenceBindingListMetaData('audiobook.bindings.next'),
      )..addCollection(preferenceCollection),
      prevChapter: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.mediaTrackPrevious)],
        const PreferenceBindingListMetaData('audiobook.bindings.prev'),
      )..addCollection(preferenceCollection),
      toggleBookmark: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyB, ctrl: true)],
        const PreferenceBindingListMetaData('audiobook.bindings.bookmark'),
      )..addCollection(preferenceCollection),
      openNote: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
        const PreferenceBindingListMetaData('audiobook.bindings.note'),
      )..addCollection(preferenceCollection),
    ),
    // subtitle: Setting( TODO
    //   true,
    //   const PreferenceBoolMetaData('audiobook.subtitle'),
    // ),
    chapters: chapterSettings('audiobook'),
  ),
  videoSettings: (
    volume: Setting(50.0, const PreferenceDoubleMetaData('video.volume'))
      ..addCollection(preferenceCollection),
    speed: Setting(1.0, const PreferenceDoubleMetaData('video.speed'))
      ..addCollection(preferenceCollection),
    subtitles: Setting(true, const PreferenceBoolMetaData('video.subtitles'))
      ..addCollection(preferenceCollection),
    subtitleLanguage: Setting(
      '',
      const PreferenceStringMetaData('video.subtitlelanguage'),
    )..addCollection(preferenceCollection),
    bindings: (
      playPause: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.space)],
        const PreferenceBindingListMetaData('video.bindings.playpause'),
      )..addCollection(preferenceCollection),
      seekForward: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowRight)],
        const PreferenceBindingListMetaData('video.bindings.seekforward'),
      )..addCollection(preferenceCollection),
      seekBackward: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowLeft)],
        const PreferenceBindingListMetaData('video.bindings.seekbackward'),
      )..addCollection(preferenceCollection),
      volumeUp: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowUp)],
        const PreferenceBindingListMetaData('video.bindings.volumeup'),
      )..addCollection(preferenceCollection),
      volumeDown: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowDown)],
        const PreferenceBindingListMetaData('video.bindings.volumedown'),
      )..addCollection(preferenceCollection),
      toggleFullscreen: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyF)],
        const PreferenceBindingListMetaData('video.bindings.fullscreen'),
      )..addCollection(preferenceCollection),
      nextChapter: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
        const PreferenceBindingListMetaData('video.bindings.next'),
      )..addCollection(preferenceCollection),
      prevChapter: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyP, ctrl: true)],
        const PreferenceBindingListMetaData('video.bindings.prev'),
      )..addCollection(preferenceCollection),
      toggleBookmark: Setting(
        <InputBinding>[const KeyBind(LogicalKeyboardKey.keyB, ctrl: true)],
        const PreferenceBindingListMetaData('video.bindings.bookmark'),
      )..addCollection(preferenceCollection),
      openNote: Setting(
        <InputBinding>[
          const KeyBind(LogicalKeyboardKey.keyN, ctrl: true, shift: true),
        ],
        const PreferenceBindingListMetaData('video.bindings.note'),
      )..addCollection(preferenceCollection),
    ),
    chapters: chapterSettings('video'),
  ),
  update: (
    enabled: Setting(true, const PreferenceBoolMetaData('update.enabled'))
      ..addCollection(preferenceCollection),
    channel: Setting(
      UpdateChannel.beta,
      const PreferenceEnumMetaData('update.channel', UpdateChannel.values),
    )..addCollection(preferenceCollection),
    minor: Setting(true, const PreferenceBoolMetaData('update.minor'))
      ..addCollection(preferenceCollection),
    patch: Setting(true, const PreferenceBoolMetaData('update.patch'))
      ..addCollection(preferenceCollection),
    lastnotified: Setting(
      Version.none,
      const VersionMetaData('update.lastnotified'),
    )..addCollection(preferenceCollection),
    lastnotifiednightly: Setting(
      '',
      const PreferenceStringMetaData('update.lastnotifiednightly'),
    )..addCollection(preferenceCollection),
  ),
  sync: (
    mode: Setting(
      SyncMode.lan,
      const PreferenceEnumMetaData(
        'sync.mode',
        SyncMode.values,
        labels: {
          SyncMode.none: "Don't sync",
          SyncMode.file: 'Local database file',
          SyncMode.lan: 'LAN Sync',
        },
      ),
    )..addCollection(preferenceCollection),
    path: Setting(
      null as Directory?,
      const PreferenceDirectoryMetaData('sync.path'),
    )..addCollection(preferenceCollection),
    lan: (
      deviceName: Setting(
        Platform.localHostname,
        const PreferenceStringMetaData('sync.lan.devicename'),
      )..addCollection(preferenceCollection),
      discoverable: Setting(
        true,
        const PreferenceBoolMetaData('sync.lan.discoverable'),
      )..addCollection(preferenceCollection),
      autoSync: Setting(true, const PreferenceBoolMetaData('sync.lan.autosync'))
        ..addCollection(preferenceCollection),
      livesync: Setting(true, const PreferenceBoolMetaData('sync.lan.livesync'))
        ..addCollection(preferenceCollection),
      tailscale: (
        enabled: Setting(
          false,
          const PreferenceBoolMetaData('sync.lan.tailscale.enabled'),
        )..addCollection(preferenceCollection),
        controlUrl: Setting(
          '',
          const PreferenceStringMetaData('sync.lan.tailscale.controlurl'),
        )..addCollection(preferenceCollection),
      ),
    ),
  ),
  readerSettings: (
    panel: (
      open: Setting(false, const PreferenceBoolMetaData('reader.panel.open'))
        ..addCollection(preferenceCollection),
      tab: Setting(
        ReaderPanelTab.contents,
        const PreferenceEnumMetaData('reader.panel.tab', ReaderPanelTab.values),
      )..addCollection(preferenceCollection),
    ),
    dock: (
      enabled: Setting(
        true,
        const PreferenceBoolMetaData('reader.dock.enabled'),
      )..addCollection(preferenceCollection),
      left: Setting(
        ReaderDockInfo.battery,
        _dockInfoMetaData('reader.dock.left'),
      )..addCollection(preferenceCollection),
      middle: Setting(
        ReaderDockInfo.sessionTime,
        _dockInfoMetaData('reader.dock.middle'),
      )..addCollection(preferenceCollection),
      right: Setting(
        ReaderDockInfo.clock,
        _dockInfoMetaData('reader.dock.right'),
      )..addCollection(preferenceCollection),
      progressBar: Setting(
        true,
        const PreferenceBoolMetaData('reader.dock.progressbar'),
      )..addCollection(preferenceCollection),
      style: Setting(
        ReaderDockStyle.edge,
        const PreferenceEnumMetaData(
          'reader.dock.style',
          ReaderDockStyle.values,
          labels: {
            ReaderDockStyle.edge: 'Edge to edge',
            ReaderDockStyle.floating: 'Floating',
          },
        ),
      )..addCollection(preferenceCollection),
    ),
    imagelistreader: (
      mode: Setting(
        ReaderMode.paginated,
        _readerModeMetaData('imagelistreader.mode'),
      )..addCollection(preferenceCollection),
      margin: (
        top: Setting(
          0,
          const PreferenceIntMetaData('imagelistreader.margin.top'),
        )..addCollection(preferenceCollection),
        bottom: Setting(
          0,
          const PreferenceIntMetaData('imagelistreader.margin.bottom'),
        )..addCollection(preferenceCollection),
      ),
      adaptivewidth: Setting(
        true,
        const PreferenceBoolMetaData('imagelistreader.adaptivewidth'),
      )..addCollection(preferenceCollection),
      width: Setting(
        70.0,
        const PreferenceDoubleMetaData('imagelistreader.width'),
      )..addCollection(preferenceCollection),
      music: Setting(
        true,
        const PreferenceBoolMetaData('imagelistreader.music'),
      )..addCollection(preferenceCollection),
      volume: Setting(
        50.0,
        const PreferenceDoubleMetaData('imagelistreader.volume'),
      )..addCollection(preferenceCollection),
      bindings: (
        nextChapter: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowRight),
            const SwipeGesture(SwipeDirection.left),
          ],
          const PreferenceBindingListMetaData('imagelistreader.bindings.next'),
        )..addCollection(preferenceCollection),
        prevChapter: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowLeft),
            const SwipeGesture(SwipeDirection.right),
          ],
          const PreferenceBindingListMetaData('imagelistreader.bindings.prev'),
        )..addCollection(preferenceCollection),
        toggleBookmark: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyB, ctrl: true)],
          const PreferenceBindingListMetaData(
            'imagelistreader.bindings.bookmark',
          ),
        )..addCollection(preferenceCollection),
        openNote: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
          const PreferenceBindingListMetaData('imagelistreader.bindings.note'),
        )..addCollection(preferenceCollection),
        jumpDown: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowDown),
            const KeyBind(LogicalKeyboardKey.space),
            const SwipeGesture(SwipeDirection.up),
          ],
          const PreferenceBindingListMetaData(
            'imagelistreader.bindings.jumpdown',
          ),
        )..addCollection(preferenceCollection),
        jumpUp: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowUp),
            const SwipeGesture(SwipeDirection.down),
          ],
          const PreferenceBindingListMetaData(
            'imagelistreader.bindings.jumpup',
          ),
        )..addCollection(preferenceCollection),
        pageRight: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowRight)],
          const PreferenceBindingListMetaData(
            'imagelistreader.bindings.pageright',
          ),
        )..addCollection(preferenceCollection),
        pageLeft: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowLeft)],
          const PreferenceBindingListMetaData(
            'imagelistreader.bindings.pageleft',
          ),
        )..addCollection(preferenceCollection),
      ),
    ),
    paragraphreader: (
      mode: Setting(
        ReaderMode.paginated,
        _readerModeMetaData('paragraphreader.mode'),
      )..addCollection(preferenceCollection),
      margin: (
        top: Setting(
          32,
          const PreferenceIntMetaData('paragraphreader.margin.top'),
        )..addCollection(preferenceCollection),
        bottom: Setting(
          32,
          const PreferenceIntMetaData('paragraphreader.margin.bottom'),
        )..addCollection(preferenceCollection),
      ),
      font: Setting(
        const Font(name: 'Roboto', type: FontType.google),
        const PreferenceFontMetaData('paragraphreader.font'),
      )..addCollection(preferenceCollection),
      title: Setting(
        false,
        const PreferenceBoolMetaData('paragraphreader.title'),
      )..addCollection(preferenceCollection),
      titleSettings: (
        size: Setting(
          24,
          const PreferenceIntMetaData('paragraphreader.title_settings.size'),
        )..addCollection(preferenceCollection),
        thumbBanner: Setting(
          true,
          const PreferenceBoolMetaData('paragraphreader.title_settings.banner'),
        )..addCollection(preferenceCollection),
        progressBar: Setting(
          true,
          const PreferenceBoolMetaData(
            'paragraphreader.title_settings.progressbar',
          ),
        )..addCollection(preferenceCollection),
      ),
      text: (
        adaptivewidth: Setting(
          true,
          const PreferenceBoolMetaData('paragraphreader.text.adaptivewidth'),
        )..addCollection(preferenceCollection),
        linewidth: Setting(
          70.0,
          const PreferenceDoubleMetaData('paragraphreader.text.linewidth'),
        )..addCollection(preferenceCollection),
        size: Setting(
          24,
          const PreferenceIntMetaData('paragraphreader.text.size'),
        )..addCollection(preferenceCollection),
        weight: Setting(
          0.4,
          const PreferenceDoubleMetaData('paragraphreader.text.weight'),
        )..addCollection(preferenceCollection),
        bionic: Setting(
          false,
          const PreferenceBoolMetaData('paragraphreader.text.bionic'),
        )..addCollection(preferenceCollection),
        bionicSettings: (
          bionicWheight: Setting(
            0.5,
            const PreferenceDoubleMetaData(
              'paragraphreader.text.bionic_settings.bionic_weight',
            ),
          )..addCollection(preferenceCollection),
          bionicSize: Setting(
            24,
            const PreferenceIntMetaData(
              'paragraphreader.text.bionic_settings.bionic_size',
            ),
          )..addCollection(preferenceCollection),
          letters: Setting(
            1,
            const PreferenceIntMetaData(
              'paragraphreader.text.bionic_settings.letters',
            ),
          )..addCollection(preferenceCollection),
        ),
        linespacing: Setting(
          1.5,
          const PreferenceDoubleMetaData('paragraphreader.text.linespacing'),
        )..addCollection(preferenceCollection),
        paragraphspacing: Setting(
          3.0,
          const PreferenceDoubleMetaData(
            'paragraphreader.text.paragraphspacing',
          ),
        )..addCollection(preferenceCollection),
        selectable: Setting(
          true,
          const PreferenceBoolMetaData('paragraphreader.text.selectable'),
        )..addCollection(preferenceCollection),
        bionicreading: Setting(
          true,
          const PreferenceBoolMetaData('paragraphreader.text.bionicreading'),
        )..addCollection(preferenceCollection),
        bionicweight: Setting(
          0.5,
          const PreferenceDoubleMetaData('paragraphreader.text.bionicweight'),
        )..addCollection(preferenceCollection),
      ),
      replacements: Setting(
        <TextReplacement>[],
        const PreferenceReplaceListMetaData('paragraphreader.replacements'),
      )..addCollection(preferenceCollection),
      music: Setting(
        true,
        const PreferenceBoolMetaData('paragraphreader.music'),
      )..addCollection(preferenceCollection),
      volume: Setting(
        50.0,
        const PreferenceDoubleMetaData('paragraphreader.volume'),
      )..addCollection(preferenceCollection),
      tts: (
        language: Setting(
          'en-US',
          const PreferenceStringMetaData('paragraphreader.tts.language'),
        )..addCollection(preferenceCollection),
        rate: Setting(
          1.0,
          const PreferenceDoubleMetaData('paragraphreader.tts.rate'),
        )..addCollection(preferenceCollection),
        pitch: Setting(
          1.0,
          const PreferenceDoubleMetaData('paragraphreader.tts.pitch'),
        )..addCollection(preferenceCollection),
        volume: Setting(
          1.0,
          const PreferenceDoubleMetaData('paragraphreader.tts.volume'),
        )..addCollection(preferenceCollection),
        regularise: (
          enabled: Setting(
            true,
            const PreferenceBoolMetaData(
              'paragraphreader.tts.regularise.enabled',
            ),
          )..addCollection(preferenceCollection),
          stripSeparators: Setting(
            true,
            const PreferenceBoolMetaData(
              'paragraphreader.tts.regularise.strip_separators',
            ),
          )..addCollection(preferenceCollection),
          collapseBlankLines: Setting(
            true,
            const PreferenceBoolMetaData(
              'paragraphreader.tts.regularise.collapse_blank_lines',
            ),
          )..addCollection(preferenceCollection),
        ),
      ),
      bindings: (
        nextChapter: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowRight),
            const SwipeGesture(SwipeDirection.left),
          ],
          const PreferenceBindingListMetaData('paragraphreader.bindings.next'),
        )..addCollection(preferenceCollection),
        prevChapter: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowLeft),
            const SwipeGesture(SwipeDirection.right),
          ],
          const PreferenceBindingListMetaData('paragraphreader.bindings.prev'),
        )..addCollection(preferenceCollection),
        toggleBookmark: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyB, ctrl: true)],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.bookmark',
          ),
        )..addCollection(preferenceCollection),
        openNote: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
          const PreferenceBindingListMetaData('paragraphreader.bindings.note'),
        )..addCollection(preferenceCollection),
        jumpDown: Setting(
          <InputBinding>[
            const KeyBind(LogicalKeyboardKey.arrowDown),
            const KeyBind(LogicalKeyboardKey.space),
          ],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.jumpdown',
          ),
        )..addCollection(preferenceCollection),
        jumpUp: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowUp)],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.jumpup',
          ),
        )..addCollection(preferenceCollection),
        pageRight: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowRight)],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.pageright',
          ),
        )..addCollection(preferenceCollection),
        pageLeft: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.arrowLeft)],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.pageleft',
          ),
        )..addCollection(preferenceCollection),
        toggleTts: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyP)],
          const PreferenceBindingListMetaData(
            'paragraphreader.bindings.toggletts',
          ),
        )..addCollection(preferenceCollection),
      ),
    ),
    epubreader: (
      text: (
        size: Setting(16, const PreferenceIntMetaData('epubreader.text.size'))
          ..addCollection(preferenceCollection),
        linespacing: Setting(
          1.25,
          const PreferenceDoubleMetaData('epubreader.text.linespacing'),
        )..addCollection(preferenceCollection),
      ),
      bindings: (
        openNote: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
          const PreferenceBindingListMetaData('epubreader.bindings.note'),
        )..addCollection(preferenceCollection),
      ),
    ),
    pdfreader: (
      bindings: (
        openNote: Setting(
          <InputBinding>[const KeyBind(LogicalKeyboardKey.keyN, ctrl: true)],
          const PreferenceBindingListMetaData('pdfreader.bindings.note'),
        )..addCollection(preferenceCollection),
      ),
    ),
  ),
);
