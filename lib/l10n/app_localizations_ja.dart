// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appTitle => 'Gifolomora';

  @override
  String get settingsTooltip => '設定';

  @override
  String get aboutTooltip => 'このアプリについて';

  @override
  String get exitDialogTitle => 'Gifolomora を終了しますか？';

  @override
  String get exitDialogMessage => '保存されていない作業内容があります。本当に終了しますか？';

  @override
  String get exitConfirmLabel => '終了';

  @override
  String get commonCancel => 'キャンセル';

  @override
  String get commonClear => 'クリア';

  @override
  String get commonClearAll => 'すべてクリア';

  @override
  String get commonDone => '完了';

  @override
  String get commonRetry => '再試行';

  @override
  String get commonReadingFile => 'ファイルを読み込み中…';

  @override
  String get commonProcessing => '処理中…';

  @override
  String commonProcessingPercent(int percent) {
    return '$percent% 処理中…';
  }

  @override
  String get commonRegenerate => '再生成';

  @override
  String get commonGeneratePreview => 'プレビューを生成';

  @override
  String get commonExportGif => 'GIFを書き出す';

  @override
  String get commonExportCancelled => '書き出しがキャンセルされました';

  @override
  String get commonSelectGif => 'GIFを選択';

  @override
  String get commonTapToSelectGif => 'タップしてGIFを選択';

  @override
  String get commonPreview => 'プレビュー';

  @override
  String get commonReset => 'リセット';

  @override
  String get commonOriginal => 'オリジナル';

  @override
  String get commonOff => 'オフ';

  @override
  String get commonOptions => 'オプション';

  @override
  String get commonSpeed => '速度';

  @override
  String get commonFontSizeLabel => 'フォントサイズ';

  @override
  String commonFileDimensions(int width, int height) {
    return '$width×$height px';
  }

  @override
  String get commonSaveLocationHint => 'ファイルの保存先を選択するよう求められます。';

  @override
  String get homeSectionCreateOverline => 'ここから開始';

  @override
  String get homeSectionCreateTitle => 'GIFを作成';

  @override
  String get homeSectionRefineOverline => 'ツールキット';

  @override
  String get homeSectionRefineTitle => '編集と最適化';

  @override
  String homeDropUnsupported(String ext) {
    return '.$ext はサポートされていません。ビデオまたはGIFをドロップしてください。';
  }

  @override
  String get homeDropVideoOrGif => 'ビデオまたはGIFをドロップ';

  @override
  String homeVersionBadge(String version) {
    return 'v$version';
  }

  @override
  String get homeDragDropHint => 'ファイルをどこかにドラッグ＆ドロップして開始';

  @override
  String get homeRecentsOverline => '履歴';

  @override
  String get homeRecentsTitle => '最近の書き出し';

  @override
  String get homeRemoveRecentTitle => '最近のエクスポートを削除しますか？';

  @override
  String get homeRemoveRecentMessage => 'このエクスポートを履歴から削除しますか？';

  @override
  String get homeRemoveRecentAction => '削除';

  @override
  String get homeTimeJustNow => 'たった今';

  @override
  String homeTimeMinutesAgo(int minutes) {
    return '$minutes分前';
  }

  @override
  String homeTimeHoursAgo(int hours) {
    return '$hours時間前';
  }

  @override
  String homeTimeDaysAgo(int days) {
    return '$days日前';
  }

  @override
  String get toolVideoStudioLabel => 'ビデオスタジオ';

  @override
  String get toolVideoStudioDesc => '切り抜き、リサイズ、速度変更 — ビデオまたはGIFとして書き出し';

  @override
  String get toolImagesToGifLabel => '画像 → GIF';

  @override
  String get toolImagesToGifDesc => '一連のフレームを滑らかなループにつなぎ合わせる';

  @override
  String get toolScreenRecordLabel => '画面録画';

  @override
  String get toolScreenRecordDesc => '画面をキャプチャしてビデオスタジオで編集';

  @override
  String get toolResizeLabel => 'リサイズ';

  @override
  String get toolResizeDesc => '任意の解像度やプリセットにスケール';

  @override
  String get toolCropLabel => '切り抜き';

  @override
  String get toolCropDesc => 'ドラッグ可能な枠でフレームをトリミング';

  @override
  String get toolTextOverlayLabel => 'テキストオーバーレイ';

  @override
  String get toolTextOverlayDesc => 'GIFにスタイル付きのキャプションを追加';

  @override
  String get toolOptimizeLabel => 'GIFを最適化';

  @override
  String get toolOptimizeDesc => 'ファイルサイズを最小限に圧縮';

  @override
  String get toolEffectsLabel => 'エフェクト';

  @override
  String get toolEffectsDesc => '逆再生や再生速度の変更';

  @override
  String get toolToWebmLabel => 'WebMへ変換';

  @override
  String get toolToWebmDesc => 'ビデオまたはGIFをWebMに変換';

  @override
  String get settingsScreenTitle => '設定';

  @override
  String get settingsSoftwarePreviewTitle => 'ソフトウェアプレビューレンダリング';

  @override
  String get settingsSoftwarePreviewDesc =>
      '一部のGPUでビデオスタジオのプレビュー時に発生する、稀な黒いちらつきを修正します。CPU使用率が増加し、プレビューは最大1080pに制限されます。書き出しには影響しません。次回エディタを開いた時に適用されます。';

  @override
  String get settingsLanguageTitle => '言語';

  @override
  String get settingsLanguageDesc => 'アプリの表示言語を選択してください。';

  @override
  String get settingsLanguageSystemDefault => 'システムのデフォルト';

  @override
  String get settingsLogsClear => 'ログを消去';

  @override
  String get settingsLogsClearDesc => '現在のアプリログを削除';

  @override
  String get settingsLogsClearConfirm => '現在のアプリログを消去しますか？この操作は元に戻せません。';

  @override
  String get settingsLogsCleared => 'ログを消去しました。';

  @override
  String get settingsLogsClearError => 'ログを消去できませんでした。';

  @override
  String get settingsLogsSection => 'ログ';

  @override
  String get settingsLogsOpen => 'ログファイルを開く';

  @override
  String get settingsLogsDesc => 'アプリのログを表示';

  @override
  String get settingsLogsError => 'ログファイルを開けませんでした。';

  @override
  String get settingsSectionGeneral => '一般';

  @override
  String get settingsAboutDesc => 'バージョン、クレジット、ライセンス';

  @override
  String get cropAppBarTitle => 'GIFを切り抜き';

  @override
  String get cropStepCropArea => '切り抜きエリア';

  @override
  String get cropStepCropAreaSubtitle => '角をドラッグして調整 ・ 中をドラッグして移動';

  @override
  String cropSizeLabel(int width, int height) {
    return '$width×${height}px';
  }

  @override
  String get cropCouldNotReadDims => 'GIFの寸法を読み取れませんでした — 切り抜きは利用できません';

  @override
  String get resizeAppBarTitle => 'GIFをリサイズ';

  @override
  String get resizeStepOutputSize => '出力サイズ';

  @override
  String get resizePresetsLabel => 'プリセット';

  @override
  String get resizeTargetWidth => '目標幅';

  @override
  String resizeOutputLabel(int width, int height) {
    return '出力: $width×${height}px';
  }

  @override
  String get effectsAppBarTitle => 'エフェクト';

  @override
  String get effectsStepEffect => 'エフェクト';

  @override
  String get effectsModeLabel => 'モード';

  @override
  String get effectsReverseLabel => '逆再生';

  @override
  String get effectsReverseSubtitle => '後ろ向きに再生';

  @override
  String get effectsSpeedSubtitle => 'テンポを変更';

  @override
  String get effectsSpeedSlower => '0.25倍 遅い';

  @override
  String get effectsSpeedFaster => '4倍 速い';

  @override
  String get effectsSpeedLabelOriginal => '1倍 (オリジナル)';

  @override
  String effectsSpeedLabelSlower(String speed) {
    return '$speed倍 (遅い)';
  }

  @override
  String effectsSpeedLabelFaster(String speed) {
    return '$speed倍 (速い)';
  }

  @override
  String get optimizeAppBarTitle => 'GIFを最適化';

  @override
  String get optimizeStepCompression => '圧縮';

  @override
  String get optimizeColorsLabel => 'カラー';

  @override
  String get optimizeLossyLabel => '損失あり (Lossy)';

  @override
  String get optimizeRemoveFrames => 'フレームを削除';

  @override
  String get optimizeKeepAll => 'すべて保持';

  @override
  String get optimizeFrameDropQuarter => '1 / 4';

  @override
  String get optimizeFrameDropThird => '1 / 3';

  @override
  String get optimizeFrameDropHalf => '1 / 2';

  @override
  String get imagesToGifAppBarTitle => '画像 → GIF';

  @override
  String get imagesStepSelectFrames => 'フレームを選択';

  @override
  String get imagesStepSelectFramesSubtitle => '再生したい順序で画像を選択';

  @override
  String get imagesTapToSelectImages => 'タップして画像を選択';

  @override
  String imagesFrameCountOne(int count) {
    return '$count フレーム';
  }

  @override
  String imagesFrameCountOther(int count) {
    return '$count フレーム';
  }

  @override
  String get imagesAddMore => 'さらに追加';

  @override
  String get imagesFrameRateLabel => 'フレームレート';

  @override
  String get imagesWidthLabel => '幅';

  @override
  String get imagesStepCaption => 'キャプション';

  @override
  String get imagesStepCaptionSubtitle => 'すべてのフレームに描画されるオプションのテキスト';

  @override
  String get imagesStepOptimizeGif => 'GIFを最適化';

  @override
  String get imagesStepOptimizeGifSubtitle => '色数とファイルサイズを削減';

  @override
  String get imagesNoFontWarning => 'システムフォントが見つかりません。テキストオーバーレイが失敗する可能性があります。';

  @override
  String get imagesCaptionHint => 'スキップする場合は空のままにしてください…';

  @override
  String get imagesPositionLabel => '位置';

  @override
  String get imagesPositionTop => '上';

  @override
  String get imagesPositionCenter => '中央';

  @override
  String get imagesPositionBottom => '下';

  @override
  String get imagesColorLabel => '色';

  @override
  String get imagesColorWhite => '白';

  @override
  String get imagesColorYellow => '黄';

  @override
  String get imagesColorBlack => '黒';

  @override
  String get imagesColorRed => '赤';

  @override
  String get imagesOptimizeToggleLabel => '出力GIFを最適化';

  @override
  String get textOverlayAppBarTitle => 'テキストオーバーレイ';

  @override
  String get textOverlayStepEditText => 'テキストを編集';

  @override
  String get textOverlayStepEditTextSubtitle => 'ドラッグで配置 ・ タップで選択';

  @override
  String get textOverlayCannotReadDims => '寸法を読み取れません';

  @override
  String get textOverlayFontWarning =>
      'システムフォントが見つかりません。生成時にテキストレンダリングが失敗する可能性があります。';

  @override
  String get textOverlayTextFieldHint => 'テキスト…';

  @override
  String get textOverlayStyleLabel => 'スタイル';

  @override
  String get textOverlayFontLabel => 'フォント';

  @override
  String get textOverlayFillLabel => '塗りつぶし';

  @override
  String get textOverlayStrokeLabel => '縁取り';

  @override
  String get textOverlayStrokeWidthLabel => '縁取りの幅';

  @override
  String get textOverlayLayersTitle => 'テキストレイヤー';

  @override
  String get textOverlayNoTextYet => 'まだテキストがありません。「追加」をタップして作成してください。';

  @override
  String get textOverlayAdd => '追加';

  @override
  String get textOverlayEmptyPlaceholder => '(空)';

  @override
  String get webmAppBarTitle => 'WebMへ変換';

  @override
  String webmRejectedToastOne(int count) {
    return '$count 個のファイルをスキップしました — 1バッチにつき最大20個までです';
  }

  @override
  String webmRejectedToastOther(int count) {
    return '$count 個のファイルをスキップしました — 1バッチにつき最大20個までです';
  }

  @override
  String get webmSavedToast => '保存しました';

  @override
  String webmExportedToastOne(int count) {
    return '$count 個のファイルを書き出しました';
  }

  @override
  String webmExportedToastOther(int count) {
    return '$count 個のファイルを書き出しました';
  }

  @override
  String get webmStepSelectFiles => 'ファイルを選択';

  @override
  String get webmDropHint => 'ビデオまたはGIFをドロップまたはタップして選択 (最大20個)';

  @override
  String get webmStepConvert => '変換';

  @override
  String get webmCodecLabel => 'コーデック';

  @override
  String get webmVp9 => 'VP9';

  @override
  String get webmVp9Sub => '推奨';

  @override
  String get webmAv1 => 'AV1';

  @override
  String get webmAv1Sub => '最小サイズ ・ 低速';

  @override
  String get webmQualityLabel => '品質 (CRF)';

  @override
  String get webmSharperBigger => '18 鮮明・大';

  @override
  String get webmSmallerSofter => '45 小・ソフト';

  @override
  String get webmFast => '高速';

  @override
  String get webmBalanced => 'バランス';

  @override
  String get webmBest => '最高';

  @override
  String get webmMaxWidth => '最大幅';

  @override
  String get webmKeepTransparency => '透過を保持';

  @override
  String get webmProbing => '調査中…';

  @override
  String get webmConversionFailed => '変換に失敗しました';

  @override
  String get webmQueued => '待機中';

  @override
  String get webmConverting => '変換中';

  @override
  String get webmDone => '完了';

  @override
  String get webmError => 'エラー';

  @override
  String webmConvertingProgress(int done, int total, int percent) {
    return '$total 中 $done を変換中 ・ $percent%';
  }

  @override
  String get webmConvertButton => '変換';

  @override
  String webmExportAll(int count) {
    return 'すべて書き出す ($count)';
  }

  @override
  String get webmExportSingle => 'WebMを書き出す';

  @override
  String get webmCheckAv1Again => 'AV1を再確認';

  @override
  String get webmCheckingAv1 => 'AV1を確認中…';

  @override
  String get recordAppBarTitle => '画面録画';

  @override
  String recordFailedToLoad(String error) {
    return '画面録画の読み込みに失敗しました: $error';
  }

  @override
  String get recordStepSelectMonitor => 'モニターを選択';

  @override
  String get recordStepRecord => '録画';

  @override
  String get recordButtonLabel => '録画';

  @override
  String get recordMaxDuration => '最大 10:00';

  @override
  String get recordPaused => '一時停止中';

  @override
  String get recordRecording => '録画中';

  @override
  String recordElapsedOfMax(String elapsed) {
    return '$elapsed / 10:00';
  }

  @override
  String get recordResume => '再開';

  @override
  String get recordPause => '一時停止';

  @override
  String get recordStop => '停止';

  @override
  String get recordHotkeyStart => '開始';

  @override
  String get recordHotkeyPauseResume => '一時停止 / 再開';

  @override
  String get recordAudio => 'オーディオ';

  @override
  String get recordSystemAudio => 'システムオーディオ';

  @override
  String get recordDefaultOutputDevice => 'デフォルトの出力デバイス';

  @override
  String get recordMicrophone => 'マイク';

  @override
  String get recordNoMicFound => 'マイクが見つかりません';

  @override
  String get recordDefaultInputDevice => 'デフォルトの入力デバイス';

  @override
  String get recordEditHotkeyTooltip => 'ホットキーを編集';

  @override
  String recordPressKeysFor(String label) {
    return '\"$label\" のキーを押してください';
  }

  @override
  String get recordSave => '保存';

  @override
  String get recordHotkeyConflict =>
      'その組み合わせは、他の画面録画ホットキーと競合しているか、既に他のアプリで使用されています。';

  @override
  String get recordNoDisplays => 'ディスプレイが検出されませんでした';

  @override
  String get recordDisplay => 'ディスプレイ';

  @override
  String get recordSelectDisplay => 'ディスプレイを選択';

  @override
  String get recordOutputSize => '出力サイズ';

  @override
  String get recordStorage => 'ストレージ';

  @override
  String get recordSaveLocation => '保存先';

  @override
  String get recordDefaultTempFolder => 'デフォルト (一時フォルダ)';

  @override
  String get recordChoose => '選択';

  @override
  String get recordResetToDefault => 'デフォルトにリセット';

  @override
  String get recordDeleteTempOnExit => '終了時に一時的なビデオを削除';

  @override
  String get recordChooseFolderDialogTitle => '録画したビデオの保存先フォルダを選択';

  @override
  String get sharedFileDropDefaultHint => 'タップしてファイルを選択';

  @override
  String get sharedFileDropAnyFile => 'すべてのファイル';

  @override
  String get sharedExportAndSave => '書き出し & 保存';

  @override
  String get sharedPreviewUnavailable => 'プレビューを利用できません';

  @override
  String get sharedPerFramePalettes => 'フレームごとのパレット';

  @override
  String get sharedPerFramePalettesDesc => 'ロスレスの追加圧縮、低速';

  @override
  String get studioStartOverLabel => '最初からやり直す';

  @override
  String get studioStartOverDialogTitle => '最初からやり直しますか？';

  @override
  String get studioStartOverDialogMessage => '読み込まれたファイルとすべての編集内容が破棄されます。';

  @override
  String get studioRenderingGif => 'GIFをレンダリング中…';

  @override
  String get studioEncoding => 'エンコード中…';

  @override
  String get studioTapToSelectVideoOrGif => 'タップしてビデオまたはGIFを選択';

  @override
  String get studioEditingGif => 'GIFを編集';

  @override
  String get studioEditingVideo => 'ビデオを編集';

  @override
  String get studioAudioLabel => 'オーディオ';

  @override
  String get studioNoAudioLabel => 'オーディオなし';

  @override
  String get studioChangeButton => '変更';

  @override
  String get studioZoomFit => 'フィット';

  @override
  String get studioZoomFitToWindow => 'ウィンドウに合わせる';

  @override
  String get studioZoomTooltip => 'ズーム';

  @override
  String get studioCompareLabel => '比較';

  @override
  String get studioOriginalBadge => 'オリジナル';

  @override
  String get studioCutBadge => 'カット';

  @override
  String studioPositionOfDuration(String position, String duration) {
    return '$position / $duration';
  }

  @override
  String get studioToolTrim => 'トリミング';

  @override
  String get studioToolCut => 'カット';

  @override
  String get studioToolText => 'テキスト';

  @override
  String get studioToolRotate => '回転';

  @override
  String get studioRotateLeft => '左に90°回転';

  @override
  String get studioRotateRight => '右に90°回転';

  @override
  String studioRotateQuarterTurns(int degrees) {
    return '$degrees°';
  }

  @override
  String get studioToolOptimize => '最適化';

  @override
  String get studioToolProps => 'プロパティ';

  @override
  String get studioCropDragHint => 'プレビュー上のハンドルをドラッグして切り抜きます';

  @override
  String get studioPlaybackSpeedLabel => '再生速度';

  @override
  String get studioTrimInLabel => '開始位置';

  @override
  String get studioTrimClipLabel => 'クリップ';

  @override
  String get studioTrimOutLabel => '終了位置';

  @override
  String studioGifCappedFpsHint(int maxFps) {
    return 'この長さの場合、GIFは最大 $maxFps fpsに制限されます。';
  }

  @override
  String get studioCutFromLabel => '開始';

  @override
  String get studioCutToLabel => '終了';

  @override
  String get studioCantAddSegment => 'そのセグメントは追加できません';

  @override
  String get studioMarkForRemoval => '削除対象としてマーク';

  @override
  String get studioMarkSpanHint => '削除する範囲をマークしてください';

  @override
  String studioCutOutputLabel(String duration) {
    return '出力 ≈ $duration';
  }

  @override
  String get studioNoFontWarning =>
      'システムフォントが見つかりません。テキストのレンダリングに失敗する可能性があります。';

  @override
  String get studioSetZoomToActualSize => 'ズームを100%に設定';

  @override
  String get studioResizeFitHint =>
      '「画面に合わせる」ではプレビューが拡大・縮小されるため、実際の解像度と異なる場合があります。';

  @override
  String get studioScaleLabel => 'スケール';

  @override
  String get studioScaleSmaller => '10% 小さく';

  @override
  String get studioScaleLarger => '200% 大きく';

  @override
  String get studioFrameRateLabel => 'フレームレート';

  @override
  String studioCappedFpsHint(int maxFps) {
    return 'この長さの場合、$maxFps fpsに制限されます。';
  }

  @override
  String studioGifCappedWidthHint(int width) {
    return 'GIFは幅 ${width}px に制限されます';
  }

  @override
  String get studioIgnoreGifSizeLimit => 'GIFサイズ制限を無視';

  @override
  String get studioFullSizeSlowWarning => 'フルサイズは動作が遅くなる可能性があります';

  @override
  String get studioMakeGifButton => 'GIFを作成';

  @override
  String get studioVideoTooLongTitle => 'ビデオが長すぎます';

  @override
  String get studioGifLimitMessage =>
      'GIFは40秒に制限されています。最良の結果を得るには、まずビデオをトリミングしてください。そうしない場合、最初の40秒間のみが使用されます。';

  @override
  String get studioUseFirst40s => '最初の40秒を使用';

  @override
  String get studioCouldNotCreateGif => 'GIFを作成できませんでした';

  @override
  String get studioWebmConvertHint =>
      'このGIFをWebMビデオに変換し、ビデオ編集に切り替えます。この操作は一方通行で、GIFに戻ることはできません。';

  @override
  String get studioConvertToWebmButton => 'WebMへ変換';

  @override
  String get studioCouldNotConvertWebm => 'WebMへ変換できませんでした';

  @override
  String studioSmoothLoopLabel(int ms) {
    return '滑らかなループ — 最後の ${ms}ms を最初の ${ms}ms にクロスフェード';
  }

  @override
  String get studioNounClips => 'クリップ';

  @override
  String get studioNounGifs => 'GIF';

  @override
  String studioLoopMinLengthHint(String noun) {
    return '3秒より長い $noun のみ。';
  }

  @override
  String get studioCrossfadeTooShort =>
      '速度またはトリミングによりクロスフェードするための余白が不足しています — 滑らかなループをオフにしてください。';

  @override
  String get studioLoopsSeamlessly => '末尾を先頭にディゾルブさせることで、シームレスにループします。';

  @override
  String get studioCrossfadeDurationLabel => 'クロスフェードの長さ';

  @override
  String get studioVolumeLabel => '音量';

  @override
  String get studioNoAudioCaption => 'オーディオなし';

  @override
  String get studioVolumeHint => '100% = オリジナル ・ 0% ミュート ・ 最大200%まで。';

  @override
  String get studioNoAudioTrackHint => 'このビデオにはオーディオトラックがありません。';

  @override
  String get studioFpsLowerHint =>
      '下げるとGIFのタイミングが再調整されます。削除したフレームを元に戻すことはできません。';

  @override
  String get studioFpsHigherHint => '高い = 滑らかですが、サイズが大きくなります。';

  @override
  String get studioLoopsLabel => 'ループ';

  @override
  String get studioPlaysForever => '無限再生';

  @override
  String studioPlaysThenRepeats(int count) {
    return '再生後 $count 回繰り返す';
  }

  @override
  String get studioBoomerangLabel => 'ブーメラン — シームレスなループのために逆再生';

  @override
  String get studioBackToVideoButton => 'ビデオに戻る';

  @override
  String get studioDiscardGifTitle => 'GIFの編集内容を破棄しますか？';

  @override
  String get studioDiscardGifMessage => '戻ると、GIFに対して行われたすべての変更が破棄されます。';

  @override
  String get studioDiscardButton => '破棄';

  @override
  String get studioUndoTooltip => '元に戻す';

  @override
  String get studioNothingToUndo => '元に戻す操作はありません';

  @override
  String get studioRedoTooltip => 'やり直し';

  @override
  String get studioNothingToRedo => 'やり直し操作はありません';

  @override
  String get studioApplyButton => '適用';

  @override
  String get studioAppliedToPreview => 'プレビューに適用されました';

  @override
  String get studioExportButton => '書き出し';

  @override
  String get studioGifSaved => 'GIFを保存しました';

  @override
  String get studioExportVideoTooltip => 'ビデオを書き出す';

  @override
  String get studioWebmSaved => 'WebMを保存しました';

  @override
  String get studioVideoSaved => 'ビデオを保存しました';

  @override
  String get studioCutUnavailable => '長さが不明です — カットは利用できません';

  @override
  String get studioTrimUnavailable => '長さが不明です — トリミングは利用できません';

  @override
  String get studioExportFormatTitle => '書き出し形式';

  @override
  String studioFormatOriginalTitle(String ext) {
    return 'オリジナル ($ext)';
  }

  @override
  String get studioFormatOriginalSubtitle => 'そのまま保存 ・ 再エンコードなし ・ 最速';

  @override
  String get studioFormatMp4Subtitle => 'H.264 ・ 最高の互換性 ・ ハードウェアアクセラレーション';

  @override
  String get studioFormatWebmSubtitle => 'VP9 ・ 小さなファイルサイズ ・ Webフレンドリー';

  @override
  String get toolOptimizePng => 'PNGを最適化';

  @override
  String get toolOptimizePngDesc => '透明度を保ったままPNGのサイズを縮小します。';

  @override
  String get pngIntro => 'サイズと透明度を保ってPNGを縮小します。小さくならないファイルは元のままコピーします。';

  @override
  String get pngChooseFiles => 'ファイルを選択';

  @override
  String get pngChooseFolder => 'フォルダーを選択';

  @override
  String get pngDropFilesHint => 'PNG画像をここにドロップ';

  @override
  String get pngDroppedFilesTitle => '未対応のファイル';

  @override
  String get pngDroppedFilesMessage => 'PNGファイルのみ対応のため、一部のファイルをスキップしました。';

  @override
  String pngFolderSelection(Object count) {
    return 'フォルダー: PNG $count 件';
  }

  @override
  String pngFileSelection(Object count) {
    return '選択ファイル: $count 件';
  }

  @override
  String get pngIncludeSubfolders => 'サブフォルダーを含める';

  @override
  String pngMoreFiles(Object count) {
    return 'ほか $count 件';
  }

  @override
  String get pngVisualQuality => '画質';

  @override
  String get pngQualityHint => 'バランスと最小は色が少し変わる場合があります。ロスレスはピクセルを保ちます。';

  @override
  String get pngLossless => 'ロスレス';

  @override
  String get pngBalanced => 'バランス';

  @override
  String get pngSmallest => '最小';

  @override
  String get pngProcessingTime => '処理時間';

  @override
  String get pngFast => '高速';

  @override
  String get pngThorough => '高品質';

  @override
  String get pngSaveOptimized => '最適化して保存';

  @override
  String get pngOptimizeFiles => 'PNGを最適化';

  @override
  String pngProgress(Object done, Object total) {
    return '$total 件中 $done 件完了';
  }

  @override
  String pngProcessingFile(Object name) {
    return '処理中: $name';
  }

  @override
  String get pngCancelling => 'キャンセル中…';

  @override
  String get pngErrorAnimated => 'アニメーションPNGには未対応です。アニメーションは変更されません。';

  @override
  String get pngErrorInvalid => 'PNGファイルが無効または破損しています。';

  @override
  String get pngErrorTooLarge => '画像が対応サイズを超えています。';

  @override
  String get pngErrorAccess => 'ファイルまたはフォルダーにアクセスできません。';

  @override
  String get pngResultsTitle => '最適化結果';

  @override
  String pngTotals(Object input, Object written) {
    return '合計: $input → $written';
  }

  @override
  String pngSavedSummary(Object percent, Object saved) {
    return '削減: $saved ($percent)';
  }

  @override
  String pngSavedCount(Object count) {
    return '保存: $count';
  }

  @override
  String pngFailedCount(Object count) {
    return '失敗: $count';
  }

  @override
  String pngUnsupportedCount(Object count) {
    return '未対応: $count';
  }

  @override
  String pngCancelledCount(Object count) {
    return 'キャンセル: $count';
  }

  @override
  String get pngOriginalCopied => '0% · 元ファイルをコピー';

  @override
  String get pngOutcomeFailed => 'ファイルを書き込めません';

  @override
  String get pngOutcomeUnsupported => '未対応ファイル';

  @override
  String get pngOutcomeCancelled => '処理前にキャンセル';

  @override
  String get pngTinySmaller => '<0.1% 縮小';

  @override
  String pngSmaller(Object percent) {
    return '$percent% 縮小';
  }

  @override
  String pngLarger(Object percent) {
    return '$percent% 増加 · 元ファイルをコピー';
  }

  @override
  String get commonClose => '閉じる';

  @override
  String get pngEmptyFolder => 'このフォルダーにPNGファイルがありません。';

  @override
  String get pngCancelledResultsTitle => 'キャンセル · 結果';

  @override
  String get pngTinyLarger => '<0.1% 増加 · 元ファイルをコピー';

  @override
  String pngProgressFile(Object done, Object name, Object total) {
    return '$total 件中 $done 件完了 · $name';
  }

  @override
  String get pngChooseOutputFolder => '最適化 · 保存先を選択';

  @override
  String get pngSpeedHint => '高品質は時間がかかりますが、ファイルが小さくなる場合があります。';

  @override
  String get pngNotWritten => '未書き込み';

  @override
  String get toolUpscaleImage => '画像を拡大';

  @override
  String get toolUpscaleImageDesc => '静止画をオフラインで拡大または鮮明化';

  @override
  String get upscaleIntro => 'JPEG、PNG、WebP、BMP の静止画のみ。別のファイルとして保存します。';

  @override
  String get upscaleKeep => '元のサイズを維持';

  @override
  String get upscaleEnlarge => '拡大';

  @override
  String get upscaleFit => '範囲内に収める';

  @override
  String get upscaleMaxHeight => '最大の高さ';

  @override
  String upscaleLimit(int limit) {
    return '出力の長辺は最大 $limit px';
  }

  @override
  String upscaleBounds(int limit) {
    return '幅と高さを 1～$limit px で入力してください。';
  }

  @override
  String get upscaleMethod => '処理方法';

  @override
  String get upscaleSharpen => 'シャープ化';

  @override
  String get upscaleSharpenHint => '輪郭のコントラストを高めます。';

  @override
  String get upscaleModel => '拡大モデル';

  @override
  String get upscaleModelPhotoHint =>
      '写真に最適です。Hermes Reisner による LocalSR モデル（CC BY 4.0 ライセンス）。';

  @override
  String get upscaleModelIllustrationHint =>
      'イラストや絵画に最適です。Hermes Reisner による LocalSR モデル（CC BY 4.0 ライセンス）。';

  @override
  String get upscaleModelHint => '細部が変わる場合があります。4 倍を超える部分は補間します。';

  @override
  String get upscaleExample => '例';

  @override
  String get upscaleEnhance => '画質を向上';

  @override
  String get upscaleAction => '拡大する';

  @override
  String get upscaleSkipped => 'スキップ';

  @override
  String get upscaleSkipHint => '目標サイズ以上の画像はスキップします。';

  @override
  String get upscaleFailed => '失敗';

  @override
  String get upscaleCancelled => 'キャンセル';

  @override
  String get upscaleResults => '処理結果';

  @override
  String get upscaleEmpty => '対応する画像が見つかりません。';

  @override
  String get upscaleInvalid => '無効または破損した画像です。';

  @override
  String get upscaleAnimated => 'アニメーション画像には対応していません。';

  @override
  String get upscaleProcessingError => '画像処理に失敗しました。';

  @override
  String get upscaleModelError => 'モデルをオフラインで実行できません。別の方法を選択するか、再試行してください。';

  @override
  String get upscaleProbeError => '利用可能なエンコーダーを確認できません。';

  @override
  String get upscaleVerificationError => '出力画像を検証できません。';

  @override
  String get upscaleSpace => '一時保存領域が不足しています。';

  @override
  String get upscaleEncoderFallback => '元の形式のエンコーダーがないため PNG を使用します。';

  @override
  String get upscaleAlphaFallback => '透明度を保つため PNG を使用します。';

  @override
  String get upscaleJpeg => 'JPEG の再圧縮で画質が低下する場合があります。';

  @override
  String get upscaleDepth => '色深度をチャンネルごとに 8 ビットに変換しました。';

  @override
  String get upscaleSaveAs => '名前を付けて保存';

  @override
  String get upscalePreview => 'プレビュー';

  @override
  String get upscaleBefore => '処理前';

  @override
  String get upscaleAfter => '処理後';

  @override
  String get upscaleStrength => 'モデルの強度';

  @override
  String get upscaleStrengthHint => '0% ではモデル推論を行わず、選択した拡大方法と仕上げ調整を適用します。';

  @override
  String get upscaleFinishingSharpen => '仕上げのシャープ化';

  @override
  String get upscaleSharpenAmount => 'シャープ量';

  @override
  String get upscaleFineAdjustments => '詳細調整';

  @override
  String get upscaleOutputSettings => '出力設定';

  @override
  String get upscaleOutputFormat => '出力形式';

  @override
  String get upscaleFormatOriginal => '元の形式';

  @override
  String get upscaleFormatPng => 'PNG';

  @override
  String get upscaleFormatJpeg => 'JPEG';

  @override
  String get upscaleFormatWebp => 'WebP';

  @override
  String get upscaleJpegQuality => 'JPEG 品質';

  @override
  String get upscaleJpegQualityHint => '品質の目安です。数値が高いほど細部を保ちます。';

  @override
  String get upscaleJpeg444 => '4:4:4 の色の細部を保持';

  @override
  String get upscaleJpeg100Hint => '100 でも画像は再エンコードされます。';

  @override
  String get upscaleWebpLossless => '可逆 WebP';

  @override
  String get upscaleWebpQuality => 'WebP 品質';

  @override
  String get upscaleSavePreview => '確認した画像を保存';

  @override
  String get upscaleDiscard => '破棄';

  @override
  String get upscaleApply => '適用';

  @override
  String get upscaleActualOutput => '検証済み出力';

  @override
  String upscaleOutputDetails(int width, int height, String format, int bytes) {
    return '$width × $height px · $format · $bytes バイト';
  }

  @override
  String get upscalePreviewWarning => '保存前に出力の警告を確認してください。';

  @override
  String get upscalePreviewStale => '設定が変更されました。プレビューを更新してください。';

  @override
  String get upscalePreviewRefreshing => 'プレビューを更新中…';

  @override
  String get upscalePreviewTooLarge => 'プレビューがメモリ上限を超えています。直接処理は実行できる場合があります。';

  @override
  String get upscaleSelectPreviewItem => 'プレビューする画像を選択';

  @override
  String get upscaleSourceChanged =>
      '元画像が変更されています。保存済み候補を使う前に新しいプレビューを確認してください。';

  @override
  String get upscalePreviewSaveDisabled => '現在のプレビューが完了すると保存できます。';

  @override
  String get upscalePreviewFit => '全体表示';

  @override
  String get upscalePreview100 => '100%';

  @override
  String get upscalePreviewOriginalToggle => '元画像を表示';

  @override
  String get upscalePreviewResultToggle => '結果を表示';

  @override
  String get upscaleEncoderUnavailable => '選択したエンコーダーはこのデバイスで利用できません。';

  @override
  String get studioEnhanceVideo => '動画を高画質化';

  @override
  String get studioEnhanceVideoAi => '動画を高画質化（AI）';

  @override
  String get studioEnhanceUseCpu => 'GPU の代わりに CPU を使用';

  @override
  String get studioEnhanceOriginalSize => '元のサイズ';

  @override
  String get studioEnhanceHint =>
      '適用、書き出し、GIF 作成には時間がかかります。動画プレビューで高画質化を確認するには「適用」を選択してください。';

  @override
  String studioEnhanceOutputSize(int width, int height) {
    return '出力: $width × $height px';
  }

  @override
  String get studioEnhanceApplied => 'この動画にAI高画質化を適用しました。';

  @override
  String get studioEnhanceUnavailable => 'このデバイスではAI動画高画質化を利用できません。';

  @override
  String get studioEnhanceTimingUnsupported => 'AI補正で動画のフレーム時刻を使用できませんでした。';

  @override
  String get studioEnhanceContainerUnsupported => 'AI補正でこの動画コンテナを開けませんでした。';

  @override
  String get studioEnhanceCodecUnsupported => '同梱のデコーダーでこの動画コーデックを開けませんでした。';

  @override
  String get studioEnhancePixelAspectUnsupported =>
      'AI補正でこの動画のピクセル縦横比を使用できませんでした。';

  @override
  String get studioEnhanceVideoFormatUnsupported => 'AI補正でこの動画形式を正規化できませんでした。';

  @override
  String get studioEnhanceVideoTrackUnsupported =>
      'AI補正でプレビューで選択したトラックを特定できませんでした。';

  @override
  String get studioEnhanceReadFailed =>
      'AI補正で動画をデコードできませんでした。ファイルを開き直すか、書き出し直してください。';

  @override
  String get studioEnhanceInputLimit =>
      '動画と編集内容を確認してください。AI補正で処理できるのは、テキストやスムーズループを含まない、残した部分が10分以内の動画です。';

  @override
  String get studioEnhanceAudio => 'AI補正で出力音声を準備または確認できませんでした。';

  @override
  String get studioEnhanceGpuRequired => 'この動画のAI高画質化には検証済みGPUが必要です。';

  @override
  String get studioEnhanceGpu => '動画を高画質化中（GPU）';

  @override
  String get studioEnhanceStorage => '動画の高画質化に必要な一時ストレージが不足しています。';

  @override
  String get studioEnhanceFailed => '動画の高画質化に失敗しました。';

  @override
  String get studioEnhanceTrimLimit => 'AI補正を行うには、トリミングやカットで残す動画を10分以内にしてください。';

  @override
  String get studioEnhanceReencodingAudio => '音声を再エンコード中';

  @override
  String studioEnhanceAudioStream(int index) {
    return '音声ストリーム $index';
  }

  @override
  String get studioEnhanceSdr => 'BT.709 SDRに変換して出力';

  @override
  String get studioEnhancePreparing => '動画を準備中';

  @override
  String get studioEnhanceCpu => '動画を高画質化中（CPU）';
}
