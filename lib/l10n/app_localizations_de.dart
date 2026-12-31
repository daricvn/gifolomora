// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get appTitle => 'Gifolomora';

  @override
  String get settingsTooltip => 'Einstellungen';

  @override
  String get aboutTooltip => 'Über';

  @override
  String get exitDialogTitle => 'Gifolomora beenden?';

  @override
  String get exitDialogMessage =>
      'Du hast ungespeicherte Änderungen. Möchtest du wirklich beenden?';

  @override
  String get exitConfirmLabel => 'Beenden';

  @override
  String get commonCancel => 'Abbrechen';

  @override
  String get commonClear => 'Löschen';

  @override
  String get commonClearAll => 'Alles löschen';

  @override
  String get commonDone => 'Fertig';

  @override
  String get commonRetry => 'Erneut versuchen';

  @override
  String get commonReadingFile => 'Datei wird gelesen…';

  @override
  String get commonProcessing => 'Wird verarbeitet…';

  @override
  String commonProcessingPercent(int percent) {
    return '$percent% verarbeitet…';
  }

  @override
  String get commonRegenerate => 'Neu generieren';

  @override
  String get commonGeneratePreview => 'Vorschau generieren';

  @override
  String get commonExportGif => 'GIF exportieren';

  @override
  String get commonExportCancelled => 'Export abgebrochen';

  @override
  String get commonSelectGif => 'GIF auswählen';

  @override
  String get commonTapToSelectGif => 'Tippen, um GIF auszuwählen';

  @override
  String get commonPreview => 'Vorschau';

  @override
  String get commonReset => 'Zurücksetzen';

  @override
  String get commonOriginal => 'Original';

  @override
  String get commonOff => 'Aus';

  @override
  String get commonOptions => 'Optionen';

  @override
  String get commonSpeed => 'Geschwindigkeit';

  @override
  String get commonFontSizeLabel => 'Schriftgröße';

  @override
  String commonFileDimensions(int width, int height) {
    return '$width×$height px';
  }

  @override
  String get commonSaveLocationHint =>
      'Du wirst gefragt, wo die Datei gespeichert werden soll.';

  @override
  String get homeSectionCreateOverline => 'Hier beginnen';

  @override
  String get homeSectionCreateTitle => 'GIF erstellen';

  @override
  String get homeSectionRefineOverline => 'Toolkit';

  @override
  String get homeSectionRefineTitle => 'Bearbeiten & optimieren';

  @override
  String homeDropUnsupported(String ext) {
    return '.$ext wird nicht unterstützt. Ziehe ein Video oder GIF hierher.';
  }

  @override
  String get homeDropVideoOrGif => 'Video oder GIF hierher ziehen';

  @override
  String homeVersionBadge(String version) {
    return 'v$version';
  }

  @override
  String get homeDragDropHint =>
      'Datei an eine beliebige Stelle ziehen, um zu beginnen';

  @override
  String get homeRecentsOverline => 'Verlauf';

  @override
  String get homeRecentsTitle => 'Letzte Exporte';

  @override
  String get homeRemoveRecentTitle => 'Letzten Export entfernen?';

  @override
  String get homeRemoveRecentMessage =>
      'Diesen Export aus dem Verlauf entfernen?';

  @override
  String get homeRemoveRecentAction => 'Entfernen';

  @override
  String get homeTimeJustNow => 'gerade eben';

  @override
  String homeTimeMinutesAgo(int minutes) {
    return 'vor $minutes Min.';
  }

  @override
  String homeTimeHoursAgo(int hours) {
    return 'vor $hours Std.';
  }

  @override
  String homeTimeDaysAgo(int days) {
    return 'vor $days Tg.';
  }

  @override
  String get toolVideoStudioLabel => 'Video Studio';

  @override
  String get toolVideoStudioDesc =>
      'Zuschneiden, skalieren & Geschwindigkeit — Export als Video oder GIF';

  @override
  String get toolImagesToGifLabel => 'Bilder → GIF';

  @override
  String get toolImagesToGifDesc =>
      'Eine Sequenz von Bildern zu einer flüssigen Schleife zusammenfügen';

  @override
  String get toolScreenRecordLabel => 'Bildschirmaufnahme';

  @override
  String get toolScreenRecordDesc =>
      'Bildschirm aufnehmen, dann im Video Studio bearbeiten';

  @override
  String get toolResizeLabel => 'Größe ändern';

  @override
  String get toolResizeDesc =>
      'Auf eine beliebige Auflösung oder Voreinstellung skalieren';

  @override
  String get toolCropLabel => 'Zuschneiden';

  @override
  String get toolCropDesc => 'Rahmen mit einem ziehbaren Rechteck zuschneiden';

  @override
  String get toolTextOverlayLabel => 'Textüberlagerung';

  @override
  String get toolTextOverlayDesc =>
      'Stilisierte Untertitel zu jedem GIF hinzufügen';

  @override
  String get toolOptimizeLabel => 'GIF optimieren';

  @override
  String get toolOptimizeDesc => 'Für die kleinste Dateigröße komprimieren';

  @override
  String get toolEffectsLabel => 'Effekte';

  @override
  String get toolEffectsDesc =>
      'Rückwärts abspielen oder Wiedergabegeschwindigkeit ändern';

  @override
  String get toolToWebmLabel => 'Zu WebM';

  @override
  String get toolToWebmDesc => 'Video oder GIF in WebM umwandeln';

  @override
  String get settingsScreenTitle => 'Einstellungen';

  @override
  String get settingsSoftwarePreviewTitle => 'Software-Vorschau-Rendering';

  @override
  String get settingsSoftwarePreviewDesc =>
      'Behebt seltenes schwarzes Flackern in der Video Studio-Vorschau auf einigen GPUs. Verbraucht mehr CPU und begrenzt die Vorschau auf 1080p. Exporte sind nie betroffen. Wird beim nächsten Öffnen des Editors wirksam.';

  @override
  String get settingsLanguageTitle => 'Sprache';

  @override
  String get settingsLanguageDesc => 'Wähle die Anzeigesprache der App.';

  @override
  String get settingsLanguageSystemDefault => 'Systemstandard';

  @override
  String get settingsLogsClear => 'Protokoll löschen';

  @override
  String get settingsLogsClearDesc =>
      'Aktuelle App-Protokolleinträge entfernen';

  @override
  String get settingsLogsClearConfirm =>
      'Aktuelles App-Protokoll löschen? Dies kann nicht rückgängig gemacht werden.';

  @override
  String get settingsLogsCleared => 'Protokoll gelöscht.';

  @override
  String get settingsLogsClearError =>
      'Protokoll konnte nicht gelöscht werden.';

  @override
  String get settingsLogsSection => 'Protokolle';

  @override
  String get settingsLogsOpen => 'Protokolldatei öffnen';

  @override
  String get settingsLogsDesc => 'App-Protokoll anzeigen';

  @override
  String get settingsLogsError =>
      'Protokolldatei konnte nicht geöffnet werden.';

  @override
  String get settingsSectionGeneral => 'Allgemein';

  @override
  String get settingsAboutDesc => 'Version, Danksagungen und Lizenzen';

  @override
  String get cropAppBarTitle => 'GIF zuschneiden';

  @override
  String get cropStepCropArea => 'Zuschneidebereich';

  @override
  String get cropStepCropAreaSubtitle =>
      'Ecken zum Anpassen ziehen · Innen zum Verschieben ziehen';

  @override
  String cropSizeLabel(int width, int height) {
    return '$width×${height}px';
  }

  @override
  String get cropCouldNotReadDims =>
      'GIF-Abmessungen konnten nicht gelesen werden — Zuschneiden nicht verfügbar';

  @override
  String get resizeAppBarTitle => 'GIF-Größe ändern';

  @override
  String get resizeStepOutputSize => 'Ausgabegröße';

  @override
  String get resizePresetsLabel => 'Voreinstellungen';

  @override
  String get resizeTargetWidth => 'Zielbreite';

  @override
  String resizeOutputLabel(int width, int height) {
    return 'Ausgabe: $width×${height}px';
  }

  @override
  String get effectsAppBarTitle => 'Effekte';

  @override
  String get effectsStepEffect => 'Effekt';

  @override
  String get effectsModeLabel => 'Modus';

  @override
  String get effectsReverseLabel => 'Rückwärts';

  @override
  String get effectsReverseSubtitle => 'Rückwärts abspielen';

  @override
  String get effectsSpeedSubtitle => 'Tempo ändern';

  @override
  String get effectsSpeedSlower => '0,25× langsamer';

  @override
  String get effectsSpeedFaster => '4× schneller';

  @override
  String get effectsSpeedLabelOriginal => '1× (Original)';

  @override
  String effectsSpeedLabelSlower(String speed) {
    return '$speed× (langsamer)';
  }

  @override
  String effectsSpeedLabelFaster(String speed) {
    return '$speed× (schneller)';
  }

  @override
  String get optimizeAppBarTitle => 'GIF optimieren';

  @override
  String get optimizeStepCompression => 'Komprimierung';

  @override
  String get optimizeColorsLabel => 'Farben';

  @override
  String get optimizeLossyLabel => 'Verlustbehaftet';

  @override
  String get optimizeRemoveFrames => 'Frames entfernen';

  @override
  String get optimizeKeepAll => 'Alle behalten';

  @override
  String get optimizeFrameDropQuarter => '1 / 4';

  @override
  String get optimizeFrameDropThird => '1 / 3';

  @override
  String get optimizeFrameDropHalf => '1 / 2';

  @override
  String get imagesToGifAppBarTitle => 'Bilder → GIF';

  @override
  String get imagesStepSelectFrames => 'Frames auswählen';

  @override
  String get imagesStepSelectFramesSubtitle =>
      'Wähle die Bilder in der Reihenfolge aus, in der sie abgespielt werden sollen';

  @override
  String get imagesTapToSelectImages => 'Tippen, um Bilder auszuwählen';

  @override
  String imagesFrameCountOne(int count) {
    return '$count Frame';
  }

  @override
  String imagesFrameCountOther(int count) {
    return '$count Frames';
  }

  @override
  String get imagesAddMore => 'Mehr hinzufügen';

  @override
  String get imagesFrameRateLabel => 'Bildrate';

  @override
  String get imagesWidthLabel => 'Breite';

  @override
  String get imagesStepCaption => 'Untertitel';

  @override
  String get imagesStepCaptionSubtitle => 'Optionaler Text auf jedem Frame';

  @override
  String get imagesStepOptimizeGif => 'GIF optimieren';

  @override
  String get imagesStepOptimizeGifSubtitle =>
      'Farben und Dateigröße reduzieren';

  @override
  String get imagesNoFontWarning =>
      'Keine Systemschriftart gefunden. Textüberlagerung könnte fehlschlagen.';

  @override
  String get imagesCaptionHint => 'Leer lassen zum Überspringen…';

  @override
  String get imagesPositionLabel => 'Position';

  @override
  String get imagesPositionTop => 'Oben';

  @override
  String get imagesPositionCenter => 'Mitte';

  @override
  String get imagesPositionBottom => 'Unten';

  @override
  String get imagesColorLabel => 'Farbe';

  @override
  String get imagesColorWhite => 'Weiß';

  @override
  String get imagesColorYellow => 'Gelb';

  @override
  String get imagesColorBlack => 'Schwarz';

  @override
  String get imagesColorRed => 'Rot';

  @override
  String get imagesOptimizeToggleLabel => 'Ausgabe-GIF optimieren';

  @override
  String get textOverlayAppBarTitle => 'Textüberlagerung';

  @override
  String get textOverlayStepEditText => 'Text bearbeiten';

  @override
  String get textOverlayStepEditTextSubtitle =>
      'Zum Positionieren ziehen · zum Auswählen tippen';

  @override
  String get textOverlayCannotReadDims =>
      'Abmessungen können nicht gelesen werden';

  @override
  String get textOverlayFontWarning =>
      'Keine Systemschriftart gefunden. Text-Rendering könnte beim Generieren fehlschlagen.';

  @override
  String get textOverlayTextFieldHint => 'Text…';

  @override
  String get textOverlayStyleLabel => 'Stil';

  @override
  String get textOverlayFontLabel => 'Schriftart';

  @override
  String get textOverlayFillLabel => 'Füllung';

  @override
  String get textOverlayStrokeLabel => 'Kontur';

  @override
  String get textOverlayStrokeWidthLabel => 'Konturbreite';

  @override
  String get textOverlayLayersTitle => 'Textebenen';

  @override
  String get textOverlayNoTextYet =>
      'Noch kein Text. Tippe auf „Hinzufügen“, um einen zu erstellen.';

  @override
  String get textOverlayAdd => 'Hinzufügen';

  @override
  String get textOverlayEmptyPlaceholder => '(leer)';

  @override
  String get webmAppBarTitle => 'Zu WebM';

  @override
  String webmRejectedToastOne(int count) {
    return '$count Datei übersprungen — max. 20 pro Batch';
  }

  @override
  String webmRejectedToastOther(int count) {
    return '$count Dateien übersprungen — max. 20 pro Batch';
  }

  @override
  String get webmSavedToast => 'Gespeichert';

  @override
  String webmExportedToastOne(int count) {
    return '$count Datei exportiert';
  }

  @override
  String webmExportedToastOther(int count) {
    return '$count Dateien exportiert';
  }

  @override
  String get webmStepSelectFiles => 'Dateien auswählen';

  @override
  String get webmDropHint => 'Videos/GIFs ziehen oder tippen (max. 20)';

  @override
  String get webmStepConvert => 'Konvertieren';

  @override
  String get webmCodecLabel => 'Codec';

  @override
  String get webmVp9 => 'VP9';

  @override
  String get webmVp9Sub => 'empfohlen';

  @override
  String get webmAv1 => 'AV1';

  @override
  String get webmAv1Sub => 'kleinste · langsamer';

  @override
  String get webmQualityLabel => 'Qualität (CRF)';

  @override
  String get webmSharperBigger => '18 schärfer, größer';

  @override
  String get webmSmallerSofter => '45 kleiner, weicher';

  @override
  String get webmFast => 'Schnell';

  @override
  String get webmBalanced => 'Ausgewogen';

  @override
  String get webmBest => 'Beste';

  @override
  String get webmMaxWidth => 'Max. Breite';

  @override
  String get webmKeepTransparency => 'Transparenz beibehalten';

  @override
  String get webmProbing => 'Prüfung…';

  @override
  String get webmConversionFailed => 'Konvertierung fehlgeschlagen';

  @override
  String get webmQueued => 'Warteschlange';

  @override
  String get webmConverting => 'Wird konvertiert';

  @override
  String get webmDone => 'Fertig';

  @override
  String get webmError => 'Fehler';

  @override
  String webmConvertingProgress(int done, int total, int percent) {
    return 'Konvertiere $done von $total · $percent%';
  }

  @override
  String get webmConvertButton => 'Konvertieren';

  @override
  String webmExportAll(int count) {
    return 'Alle exportieren ($count)';
  }

  @override
  String get webmExportSingle => 'WebM exportieren';

  @override
  String get webmCheckAv1Again => 'AV1 erneut prüfen';

  @override
  String get webmCheckingAv1 => 'AV1 wird geprüft…';

  @override
  String get recordAppBarTitle => 'Bildschirmaufnahme';

  @override
  String recordFailedToLoad(String error) {
    return 'Bildschirmaufnahme konnte nicht geladen werden: $error';
  }

  @override
  String get recordStepSelectMonitor => 'Monitor auswählen';

  @override
  String get recordStepRecord => 'Aufnehmen';

  @override
  String get recordButtonLabel => 'Aufnehmen';

  @override
  String get recordMaxDuration => 'Max. 10:00';

  @override
  String get recordPaused => 'Pausiert';

  @override
  String get recordRecording => 'Aufnahme läuft';

  @override
  String recordElapsedOfMax(String elapsed) {
    return '$elapsed / 10:00';
  }

  @override
  String get recordResume => 'Fortsetzen';

  @override
  String get recordPause => 'Pause';

  @override
  String get recordStop => 'Stopp';

  @override
  String get recordHotkeyStart => 'Start';

  @override
  String get recordHotkeyPauseResume => 'Pause / Fortsetzen';

  @override
  String get recordAudio => 'Audio';

  @override
  String get recordSystemAudio => 'System-Audio';

  @override
  String get recordDefaultOutputDevice => 'Standard-Ausgabegerät';

  @override
  String get recordMicrophone => 'Mikrofon';

  @override
  String get recordNoMicFound => 'Kein Mikrofon gefunden';

  @override
  String get recordDefaultInputDevice => 'Standard-Eingabegerät';

  @override
  String get recordEditHotkeyTooltip => 'Hotkey bearbeiten';

  @override
  String recordPressKeysFor(String label) {
    return 'Tasten drücken für „$label“';
  }

  @override
  String get recordSave => 'Speichern';

  @override
  String get recordHotkeyConflict =>
      'Diese Kombination steht im Konflikt mit einem anderen Aufnahme-Hotkey oder wird bereits von einer anderen App verwendet.';

  @override
  String get recordNoDisplays => 'Keine Displays erkannt';

  @override
  String get recordDisplay => 'Display';

  @override
  String get recordSelectDisplay => 'Display auswählen';

  @override
  String get recordOutputSize => 'Ausgabegröße';

  @override
  String get recordStorage => 'Speicher';

  @override
  String get recordSaveLocation => 'Speicherort';

  @override
  String get recordDefaultTempFolder => 'Standard (Temp-Ordner)';

  @override
  String get recordChoose => 'Wählen';

  @override
  String get recordResetToDefault => 'Auf Standard zurücksetzen';

  @override
  String get recordDeleteTempOnExit => 'Temporäres Video beim Beenden löschen';

  @override
  String get recordChooseFolderDialogTitle =>
      'Ordner für aufgenommenes Video wählen';

  @override
  String get sharedFileDropDefaultHint => 'Tippen, um Dateien auszuwählen';

  @override
  String get sharedFileDropAnyFile => 'Beliebige Datei';

  @override
  String get sharedExportAndSave => 'Exportieren & Speichern';

  @override
  String get sharedPreviewUnavailable => 'Vorschau nicht verfügbar';

  @override
  String get sharedPerFramePalettes => 'Paletten pro Frame';

  @override
  String get sharedPerFramePalettesDesc =>
      'Verlustfreie Zusatzkomprimierung, langsamer';

  @override
  String get studioStartOverLabel => 'Neu beginnen';

  @override
  String get studioStartOverDialogTitle => 'Neu beginnen?';

  @override
  String get studioStartOverDialogMessage =>
      'Dadurch werden die geladene Datei und alle Bearbeitungen verworfen.';

  @override
  String get studioRenderingGif => 'GIF wird gerendert…';

  @override
  String get studioEncoding => 'Codierung läuft…';

  @override
  String get studioTapToSelectVideoOrGif =>
      'Tippen, um Video oder GIF auszuwählen';

  @override
  String get studioEditingGif => 'GIF bearbeiten';

  @override
  String get studioEditingVideo => 'Video bearbeiten';

  @override
  String get studioAudioLabel => 'Audio';

  @override
  String get studioNoAudioLabel => 'kein Audio';

  @override
  String get studioChangeButton => 'Ändern';

  @override
  String get studioZoomFit => 'Anpassen';

  @override
  String get studioZoomFitToWindow => 'An das Fenster anpassen';

  @override
  String get studioZoomTooltip => 'Zoom';

  @override
  String get studioCompareLabel => 'Vergleichen';

  @override
  String get studioOriginalBadge => 'ORIGINAL';

  @override
  String get studioCutBadge => 'SCHNITT';

  @override
  String studioPositionOfDuration(String position, String duration) {
    return '$position / $duration';
  }

  @override
  String get studioToolTrim => 'Zuschneiden';

  @override
  String get studioToolCut => 'Schneiden';

  @override
  String get studioToolText => 'Text';

  @override
  String get studioToolRotate => 'Drehen';

  @override
  String get studioRotateLeft => '90° nach links drehen';

  @override
  String get studioRotateRight => '90° nach rechts drehen';

  @override
  String studioRotateQuarterTurns(int degrees) {
    return '$degrees°';
  }

  @override
  String get studioToolOptimize => 'Optimieren';

  @override
  String get studioToolProps => 'Eigenschaften';

  @override
  String get studioCropDragHint =>
      'Ziehe die Griffe in der Vorschau zum Zuschneiden';

  @override
  String get studioPlaybackSpeedLabel => 'Wiedergabegeschwindigkeit';

  @override
  String get studioTrimInLabel => 'Anfang';

  @override
  String get studioTrimClipLabel => 'Clip';

  @override
  String get studioTrimOutLabel => 'Ende';

  @override
  String studioGifCappedFpsHint(int maxFps) {
    return 'Das GIF wird für diese Länge auf $maxFps fps begrenzt.';
  }

  @override
  String get studioCutFromLabel => 'Von';

  @override
  String get studioCutToLabel => 'Bis';

  @override
  String get studioCantAddSegment =>
      'Dieses Segment kann nicht hinzugefügt werden';

  @override
  String get studioMarkForRemoval => 'Zum Entfernen markieren';

  @override
  String get studioMarkSpanHint => 'Markiere einen Bereich zum Entfernen';

  @override
  String studioCutOutputLabel(String duration) {
    return 'Ausgabe ≈ $duration';
  }

  @override
  String get studioNoFontWarning =>
      'Keine Systemschriftart gefunden. Text-Rendering könnte fehlschlagen.';

  @override
  String get studioSetZoomToActualSize => 'Zoom auf 100 % setzen';

  @override
  String get studioResizeFitHint =>
      'Die Ansicht „Einpassen“ skaliert die Vorschau und zeigt möglicherweise nicht die tatsächliche Auflösung.';

  @override
  String get studioScaleLabel => 'Skalierung';

  @override
  String get studioScaleSmaller => '10% kleiner';

  @override
  String get studioScaleLarger => '200% größer';

  @override
  String get studioFrameRateLabel => 'Bildrate';

  @override
  String studioCappedFpsHint(int maxFps) {
    return 'Auf $maxFps fps begrenzt für diese Länge.';
  }

  @override
  String studioGifCappedWidthHint(int width) {
    return 'GIF auf ${width}px Breite begrenzt';
  }

  @override
  String get studioIgnoreGifSizeLimit => 'GIF-Größenbeschränkung ignorieren';

  @override
  String get studioFullSizeSlowWarning =>
      'Volle Größe läuft möglicherweise langsam';

  @override
  String get studioMakeGifButton => 'GIF erstellen';

  @override
  String get studioVideoTooLongTitle => 'Video zu lang';

  @override
  String get studioGifLimitMessage =>
      'GIFs sind auf 40 Sekunden begrenzt. Schneide das Video für beste Ergebnisse zuerst zu, sonst werden nur die ersten 40 Sekunden verwendet.';

  @override
  String get studioUseFirst40s => 'Erste 40 Sek. verwenden';

  @override
  String get studioCouldNotCreateGif => 'GIF konnte nicht erstellt werden';

  @override
  String get studioWebmConvertHint =>
      'Konvertiert dieses GIF in ein WebM-Video und wechselt dann zur Videobearbeitung. Einweg — kein Zurück zum GIF möglich.';

  @override
  String get studioConvertToWebmButton => 'In WebM umwandeln';

  @override
  String get studioCouldNotConvertWebm =>
      'Konnte nicht in WebM umgewandelt werden';

  @override
  String studioSmoothLoopLabel(int ms) {
    return 'Flüssige Schleife — überblende letzte ${ms}ms in erste ${ms}ms';
  }

  @override
  String get studioNounClips => 'Clips';

  @override
  String get studioNounGifs => 'GIFs';

  @override
  String studioLoopMinLengthHint(String noun) {
    return 'Nur $noun länger als 3 Sek.';
  }

  @override
  String get studioCrossfadeTooShort =>
      'Geschwindigkeit/Schnitt lassen zu wenig Platz für die Überblendung — schalte Flüssige Schleife aus.';

  @override
  String get studioLoopsSeamlessly =>
      'Läuft nahtlos in einer Schleife, indem das Ende in den Anfang übergeht.';

  @override
  String get studioCrossfadeDurationLabel => 'Dauer der Überblendung';

  @override
  String get studioVolumeLabel => 'Lautstärke';

  @override
  String get studioNoAudioCaption => 'Kein Audio';

  @override
  String get studioVolumeHint =>
      '100% = Original · 0% stumm · bis zu 200% lauter.';

  @override
  String get studioNoAudioTrackHint => 'Dieses Video hat keine Audiospur.';

  @override
  String get studioFpsLowerHint =>
      'Absenken passt das Timing des GIFs an; Frames können nicht wieder hinzugefügt werden.';

  @override
  String get studioFpsHigherHint => 'Höher = flüssiger, aber größer.';

  @override
  String get studioLoopsLabel => 'Schleifen';

  @override
  String get studioPlaysForever => 'Endlos abspielen';

  @override
  String studioPlaysThenRepeats(int count) {
    return 'Abspielen, dann $count× wiederholen';
  }

  @override
  String get studioBoomerangLabel =>
      'Boomerang — rückwärts für eine nahtlose Schleife';

  @override
  String get studioBackToVideoButton => 'Zurück zum Video';

  @override
  String get studioDiscardGifTitle => 'GIF-Änderungen verwerfen?';

  @override
  String get studioDiscardGifMessage =>
      'Durch Zurückgehen werden alle am GIF vorgenommenen Änderungen verworfen.';

  @override
  String get studioDiscardButton => 'Verwerfen';

  @override
  String get studioUndoTooltip => 'Rückgängig machen';

  @override
  String get studioNothingToUndo => 'Nichts zum Rückgängigmachen';

  @override
  String get studioRedoTooltip => 'Wiederholen';

  @override
  String get studioNothingToRedo => 'Nichts zum Wiederholen';

  @override
  String get studioApplyButton => 'Anwenden';

  @override
  String get studioAppliedToPreview => 'Auf Vorschau angewendet';

  @override
  String get studioExportButton => 'Exportieren';

  @override
  String get studioGifSaved => 'GIF gespeichert';

  @override
  String get studioExportVideoTooltip => 'Video exportieren';

  @override
  String get studioWebmSaved => 'WebM gespeichert';

  @override
  String get studioVideoSaved => 'Video gespeichert';

  @override
  String get studioCutUnavailable =>
      'Dauer unbekannt — Schneiden nicht verfügbar';

  @override
  String get studioTrimUnavailable =>
      'Dauer unbekannt — Zuschneiden nicht verfügbar';

  @override
  String get studioExportFormatTitle => 'Exportformat';

  @override
  String studioFormatOriginalTitle(String ext) {
    return 'Original ($ext)';
  }

  @override
  String get studioFormatOriginalSubtitle =>
      'Unverändert speichern · keine Neucodierung · am schnellsten';

  @override
  String get studioFormatMp4Subtitle =>
      'H.264 · beste Kompatibilität · hardwarebeschleunigt';

  @override
  String get studioFormatWebmSubtitle =>
      'VP9 · kleinere Dateien · webfreundlich';

  @override
  String get toolOptimizePng => 'PNG optimieren';

  @override
  String get toolOptimizePngDesc =>
      'PNG-Dateien verkleinern und Transparenz erhalten.';

  @override
  String get pngIntro =>
      'PNG-Dateien verkleinern, Abmessungen und Transparenz erhalten. Dateien ohne Einsparung werden unverändert kopiert.';

  @override
  String get pngChooseFiles => 'Datei wählen';

  @override
  String get pngChooseFolder => 'Ordner wählen';

  @override
  String get pngDropFilesHint => 'PNG-Bilder hier ablegen';

  @override
  String get pngDroppedFilesTitle => 'Nicht unterstützte Dateien';

  @override
  String get pngDroppedFilesMessage =>
      'Einige Dateien wurden übersprungen. Es werden nur PNG-Dateien unterstützt.';

  @override
  String pngFolderSelection(Object count) {
    return 'Ordner: $count PNG-Dateien';
  }

  @override
  String pngFileSelection(Object count) {
    return 'Ausgewählte Dateien: $count';
  }

  @override
  String get pngIncludeSubfolders => 'Unterordner einbeziehen';

  @override
  String pngMoreFiles(Object count) {
    return 'und $count weitere';
  }

  @override
  String get pngVisualQuality => 'Bildqualität';

  @override
  String get pngQualityHint =>
      'Ausgewogen und Kleinste können Farben leicht ändern. Verlustfrei erhält Pixel exakt.';

  @override
  String get pngLossless => 'Verlustfrei';

  @override
  String get pngBalanced => 'Ausgewogen';

  @override
  String get pngSmallest => 'Kleinste';

  @override
  String get pngProcessingTime => 'Verarbeitungszeit';

  @override
  String get pngFast => 'Schnell';

  @override
  String get pngThorough => 'Gründlich';

  @override
  String get pngSaveOptimized => 'Optimieren und speichern';

  @override
  String get pngOptimizeFiles => 'PNG optimieren';

  @override
  String pngProgress(Object done, Object total) {
    return '$done von $total fertig';
  }

  @override
  String pngProcessingFile(Object name) {
    return 'Verarbeite $name';
  }

  @override
  String get pngCancelling => 'Abbrechen…';

  @override
  String get pngErrorAnimated =>
      'Animiertes PNG nicht unterstützt; Animation bleibt erhalten.';

  @override
  String get pngErrorInvalid => 'Ungültige oder beschädigte PNG-Datei.';

  @override
  String get pngErrorTooLarge => 'Bild überschreitet Größenlimit.';

  @override
  String get pngErrorAccess => 'Datei oder Ordner nicht zugänglich.';

  @override
  String get pngResultsTitle => 'Optimierungsergebnisse';

  @override
  String pngTotals(Object input, Object written) {
    return 'Gesamt: $input → $written';
  }

  @override
  String pngSavedSummary(Object percent, Object saved) {
    return 'Gespart: $saved ($percent)';
  }

  @override
  String pngSavedCount(Object count) {
    return 'Gespeichert: $count';
  }

  @override
  String pngFailedCount(Object count) {
    return 'Fehler: $count';
  }

  @override
  String pngUnsupportedCount(Object count) {
    return 'Nicht unterstützt: $count';
  }

  @override
  String pngCancelledCount(Object count) {
    return 'Abgebrochen: $count';
  }

  @override
  String get pngOriginalCopied => '0 % · Original kopiert';

  @override
  String get pngOutcomeFailed => 'Datei konnte nicht geschrieben werden';

  @override
  String get pngOutcomeUnsupported => 'Datei nicht unterstützt';

  @override
  String get pngOutcomeCancelled => 'Vor Verarbeitung abgebrochen';

  @override
  String get pngTinySmaller => '<0,1 % kleiner';

  @override
  String pngSmaller(Object percent) {
    return '$percent % kleiner';
  }

  @override
  String pngLarger(Object percent) {
    return '$percent % größer · Original kopiert';
  }

  @override
  String get commonClose => 'Schließen';

  @override
  String get pngEmptyFolder => 'Keine PNG-Dateien in diesem Ordner.';

  @override
  String get pngCancelledResultsTitle => 'Vorgang abgebrochen · Ergebnisse';

  @override
  String get pngTinyLarger => '<0,1 % größer · Original kopiert';

  @override
  String pngProgressFile(Object done, Object name, Object total) {
    return '$done von $total · $name';
  }

  @override
  String get pngChooseOutputFolder => 'Optimieren · Ausgabeordner wählen';

  @override
  String get pngSpeedHint =>
      'Gründlich dauert länger und kann kleinere Dateien erzeugen.';

  @override
  String get pngNotWritten => 'nicht geschrieben';

  @override
  String get toolUpscaleImage => 'Bild vergrößern';

  @override
  String get toolUpscaleImageDesc => 'Bilder offline vergrößern oder schärfen';

  @override
  String get upscaleIntro =>
      'JPEG, PNG, WebP oder BMP. Nur Standbilder. Jedes Ergebnis wird separat gespeichert.';

  @override
  String get upscaleKeep => 'Originalgröße beibehalten';

  @override
  String get upscaleEnlarge => 'Vergrößern';

  @override
  String get upscaleFit => 'Einpassen';

  @override
  String get upscaleMaxHeight => 'Max. Höhe';

  @override
  String upscaleLimit(int limit) {
    return 'Längste Seite maximal $limit px';
  }

  @override
  String upscaleBounds(int limit) {
    return 'Beide Maße müssen zwischen 1 und $limit px liegen.';
  }

  @override
  String get upscaleMethod => 'Methode';

  @override
  String get upscaleSharpen => 'Schärfen';

  @override
  String get upscaleSharpenHint => 'Schärfen erhöht den Kontrast an Kanten.';

  @override
  String get upscaleModel => 'KI-Vergrößerung';

  @override
  String get upscaleModelPhotoHint =>
      'Am besten für Fotos. LocalSR-Modelle von Hermes Reisner, lizenziert unter CC BY 4.0.';

  @override
  String get upscaleModelIllustrationHint =>
      'Am besten für Zeichnungen und gemalte Bilder. LocalSR-Modelle von Hermes Reisner, lizenziert unter CC BY 4.0.';

  @override
  String get upscaleModelHint =>
      'Das Modell kann feine Details verändern. Über 4× werden zusätzliche Pixel interpoliert.';

  @override
  String get upscaleExample => 'Beispiel';

  @override
  String get upscaleEnhance => 'Verbessern';

  @override
  String get upscaleAction => 'Hochskalieren';

  @override
  String get upscaleSkipped => 'Übersprungen';

  @override
  String get upscaleSkipHint => 'Bilder ab der Zielgröße werden übersprungen.';

  @override
  String get upscaleFailed => 'Fehlgeschlagen';

  @override
  String get upscaleCancelled => 'Abgebrochen';

  @override
  String get upscaleResults => 'Bildergebnisse';

  @override
  String get upscaleEmpty => 'Keine unterstützten Bilder gefunden.';

  @override
  String get upscaleInvalid => 'Ungültiges oder beschädigtes Bild.';

  @override
  String get upscaleAnimated => 'Animierte Bilder werden nicht unterstützt.';

  @override
  String get upscaleProcessingError => 'Bildverarbeitung fehlgeschlagen.';

  @override
  String get upscaleModelError =>
      'Modell konnte offline nicht ausgeführt werden. Andere Methode wählen oder erneut versuchen.';

  @override
  String get upscaleProbeError =>
      'Verfügbare Encoder konnten nicht geprüft werden.';

  @override
  String get upscaleVerificationError =>
      'Ausgabebild konnte nicht geprüft werden.';

  @override
  String get upscaleSpace => 'Nicht genug temporärer Speicherplatz.';

  @override
  String get upscaleEncoderFallback =>
      'PNG wird verwendet, da der ursprüngliche Encoder fehlt.';

  @override
  String get upscaleAlphaFallback => 'PNG erhält die Transparenz.';

  @override
  String get upscaleJpeg => 'Erneute JPEG-Kodierung kann die Qualität mindern.';

  @override
  String get upscaleDepth => 'Farbtiefe auf 8 Bit pro Kanal reduziert.';

  @override
  String get upscaleSaveAs => 'Speichern unter';

  @override
  String get upscalePreview => 'Vorschau';

  @override
  String get upscaleBefore => 'Vorher';

  @override
  String get upscaleAfter => 'Nachher';

  @override
  String get upscaleStrength => 'Modellstärke';

  @override
  String get upscaleStrengthHint =>
      'Bei 0 % wird keine Modellberechnung ausgeführt. Verwendet werden die gewählte Skalierung und weitere Anpassungen.';

  @override
  String get upscaleFinishingSharpen => 'Abschließendes Schärfen';

  @override
  String get upscaleSharpenAmount => 'Schärfegrad';

  @override
  String get upscaleFineAdjustments => 'Feineinstellungen';

  @override
  String get upscaleOutputSettings => 'Ausgabeeinstellungen';

  @override
  String get upscaleOutputFormat => 'Ausgabeformat';

  @override
  String get upscaleFormatOriginal => 'Originalformat';

  @override
  String get upscaleFormatPng => 'PNG';

  @override
  String get upscaleFormatJpeg => 'JPEG';

  @override
  String get upscaleFormatWebp => 'WebP';

  @override
  String get upscaleJpegQuality => 'JPEG-Qualität';

  @override
  String get upscaleJpegQualityHint =>
      'Ungefährer Qualitätswert. Höhere Werte erhalten mehr Details.';

  @override
  String get upscaleJpeg444 => 'Farbdetails in 4:4:4 erhalten';

  @override
  String get upscaleJpeg100Hint => 'Auch bei 100 wird das Bild neu kodiert.';

  @override
  String get upscaleWebpLossless => 'Verlustfreies WebP';

  @override
  String get upscaleWebpQuality => 'WebP-Qualität';

  @override
  String get upscaleSavePreview => 'Geprüftes Bild speichern';

  @override
  String get upscaleDiscard => 'Verwerfen';

  @override
  String get upscaleApply => 'Übernehmen';

  @override
  String get upscaleActualOutput => 'Geprüfte Ausgabe';

  @override
  String upscaleOutputDetails(int width, int height, String format, int bytes) {
    return '$width × $height px · $format · $bytes Byte';
  }

  @override
  String get upscalePreviewWarning =>
      'Prüfen Sie die Ausgabewarnungen vor dem Speichern.';

  @override
  String get upscalePreviewStale =>
      'Einstellungen geändert. Vorschau muss aktualisiert werden.';

  @override
  String get upscalePreviewRefreshing => 'Vorschau wird aktualisiert…';

  @override
  String get upscalePreviewTooLarge =>
      'Vorschau überschreitet die Speichergrenze. Die direkte Verarbeitung kann trotzdem funktionieren.';

  @override
  String get upscaleSelectPreviewItem => 'Bild für die Vorschau auswählen';

  @override
  String get upscaleSourceChanged =>
      'Quelldatei geändert. Erstellen Sie eine neue Vorschau, bevor Sie den gespeicherten Kandidaten verwenden.';

  @override
  String get upscalePreviewSaveDisabled =>
      'Speichern ist möglich, sobald die aktuelle Vorschau fertig ist.';

  @override
  String get upscalePreviewFit => 'Einpassen';

  @override
  String get upscalePreview100 => '100 %';

  @override
  String get upscalePreviewOriginalToggle => 'Original anzeigen';

  @override
  String get upscalePreviewResultToggle => 'Ergebnis anzeigen';

  @override
  String get upscaleEncoderUnavailable =>
      'Der ausgewählte Encoder ist auf diesem Gerät nicht verfügbar.';

  @override
  String get studioEnhanceVideo => 'Video verbessern';

  @override
  String get studioEnhanceVideoAi => 'Video verbessern (KI)';

  @override
  String get studioEnhanceUseCpu => 'CPU statt GPU verwenden';

  @override
  String get studioEnhanceOriginalSize => 'Originalgröße';

  @override
  String get studioEnhanceHint =>
      'Anwenden, Exportieren oder GIF-Erstellung dauert länger. Wähle Anwenden, um die Verbesserung in der Videovorschau zu sehen.';

  @override
  String studioEnhanceOutputSize(int width, int height) {
    return 'Ausgabe: $width × $height px';
  }

  @override
  String get studioEnhanceApplied =>
      'KI-Verbesserung auf dieses Video angewendet.';

  @override
  String get studioEnhanceUnavailable =>
      'Die KI-Videoverbesserung ist auf diesem Gerät nicht verfügbar.';

  @override
  String get studioEnhanceTimingUnsupported =>
      'Die KI-Verbesserung konnte die Zeitstempel der Videobilder nicht verwenden.';

  @override
  String get studioEnhanceContainerUnsupported =>
      'Die KI-Verbesserung konnte diesen Videocontainer nicht öffnen.';

  @override
  String get studioEnhanceCodecUnsupported =>
      'Der mitgelieferte Decoder konnte diesen Videocodec nicht öffnen.';

  @override
  String get studioEnhancePixelAspectUnsupported =>
      'Die KI-Verbesserung konnte das Pixelseitenverhältnis dieses Videos nicht verwenden.';

  @override
  String get studioEnhanceVideoFormatUnsupported =>
      'Die KI-Verbesserung konnte dieses Videoformat nicht normalisieren.';

  @override
  String get studioEnhanceVideoTrackUnsupported =>
      'Die KI-Verbesserung konnte die ausgewählte Vorschauspur nicht zuordnen.';

  @override
  String get studioEnhanceReadFailed =>
      'Die KI-Verbesserung konnte das Video nicht decodieren. Öffne die Datei erneut oder exportiere sie noch einmal.';

  @override
  String get studioEnhanceInputLimit =>
      'Prüfe das Video und die Bearbeitungen. Die KI-Verbesserung unterstützt bis zu 10 Minuten ausgewähltes Video ohne Text oder weichen Übergang.';

  @override
  String get studioEnhanceAudio =>
      'Die KI-Verbesserung konnte den Ausgabeton nicht vorbereiten oder prüfen.';

  @override
  String get studioEnhanceGpuRequired =>
      'Für die KI-Verbesserung dieses Videos ist eine geprüfte GPU erforderlich.';

  @override
  String get studioEnhanceGpu => 'Video wird verbessert (GPU)';

  @override
  String get studioEnhanceStorage =>
      'Nicht genügend temporärer Speicher für die Videoverbesserung.';

  @override
  String get studioEnhanceFailed => 'Die Videoverbesserung ist fehlgeschlagen.';

  @override
  String get studioEnhanceTrimLimit =>
      'Kürze das Video oder entferne Abschnitte, damit höchstens 10 Minuten für die KI-Verbesserung übrig bleiben.';

  @override
  String get studioEnhanceReencodingAudio => 'Audio wird neu codiert';

  @override
  String studioEnhanceAudioStream(int index) {
    return 'Audiospur $index';
  }

  @override
  String get studioEnhanceSdr => 'Ausgabe in BT.709 SDR konvertiert';

  @override
  String get studioEnhancePreparing => 'Video wird vorbereitet';

  @override
  String get studioEnhanceCpu => 'Video wird verbessert (CPU)';
}
