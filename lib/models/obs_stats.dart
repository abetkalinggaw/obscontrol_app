class ObsStats {
  final String? obsVersion;
  final String? obsWebSocketVersion;
  final String? enginePlatform;
  final int? baseWidth;
  final int? baseHeight;
  final int? outputWidth;
  final int? outputHeight;
  final int? fpsNumerator;
  final int? fpsDenominator;
  final bool hasUploadSample;

  double? get configuredFps =>
      fpsNumerator != null && fpsDenominator != null && fpsDenominator! > 0
      ? fpsNumerator! / fpsDenominator!
      : null;

  final double? activeFps;
  final double? cpuUsage;
  final double? memoryUsage;
  final double? averageFrameTimeMs;
  final int? renderTotalFrames;
  final int? renderSkippedFrames;
  final int? outputTotalFrames;
  final int? outputSkippedFrames;

  // Streaming state
  final bool isStreaming;
  final int streamTimecodeSeconds;
  final int uploadBytesPerSecond;
  final int? uploadedBytes;
  final int? droppedFrames;
  final int? totalStreamFrames;

  // Recording state
  final bool isRecording;
  final bool isRecordingPaused;
  final int recordTimecodeSeconds;

  // Replay Buffer state
  final bool isReplayBufferActive;

  // Studio Mode
  final bool studioModeEnabled;
  final String currentProgramScene;
  final String currentPreviewScene;

  const ObsStats({
    this.obsVersion,
    this.obsWebSocketVersion,
    this.enginePlatform,
    this.baseWidth,
    this.baseHeight,
    this.outputWidth,
    this.outputHeight,
    this.fpsNumerator,
    this.fpsDenominator,
    this.hasUploadSample = false,

    this.activeFps,
    this.cpuUsage,
    this.memoryUsage,
    this.averageFrameTimeMs,
    this.renderTotalFrames,
    this.renderSkippedFrames,
    this.outputTotalFrames,
    this.outputSkippedFrames,
    this.isStreaming = false,
    this.streamTimecodeSeconds = 0,
    this.uploadBytesPerSecond = 0,
    this.uploadedBytes,
    this.droppedFrames,
    this.totalStreamFrames,
    this.isRecording = false,
    this.isRecordingPaused = false,
    this.recordTimecodeSeconds = 0,
    this.isReplayBufferActive = false,
    this.studioModeEnabled = false,
    this.currentProgramScene = '',
    this.currentPreviewScene = '',
  });

  ObsStats copyWith({
    String? obsVersion,
    String? obsWebSocketVersion,
    String? enginePlatform,
    int? baseWidth,
    int? baseHeight,
    int? outputWidth,
    int? outputHeight,
    int? fpsNumerator,
    int? fpsDenominator,
    bool? hasUploadSample,

    double? activeFps,
    double? cpuUsage,
    double? memoryUsage,
    double? averageFrameTimeMs,
    int? renderTotalFrames,
    int? renderSkippedFrames,
    int? outputTotalFrames,
    int? outputSkippedFrames,
    bool? isStreaming,
    int? streamTimecodeSeconds,
    int? uploadBytesPerSecond,
    int? uploadedBytes,
    int? droppedFrames,
    int? totalStreamFrames,
    bool? isRecording,
    bool? isRecordingPaused,
    int? recordTimecodeSeconds,
    bool? isReplayBufferActive,
    bool? studioModeEnabled,
    String? currentProgramScene,
    String? currentPreviewScene,
  }) {
    return ObsStats(
      obsVersion: obsVersion ?? this.obsVersion,
      obsWebSocketVersion: obsWebSocketVersion ?? this.obsWebSocketVersion,
      enginePlatform: enginePlatform ?? this.enginePlatform,
      baseWidth: baseWidth ?? this.baseWidth,
      baseHeight: baseHeight ?? this.baseHeight,
      outputWidth: outputWidth ?? this.outputWidth,
      outputHeight: outputHeight ?? this.outputHeight,
      fpsNumerator: fpsNumerator ?? this.fpsNumerator,
      fpsDenominator: fpsDenominator ?? this.fpsDenominator,
      hasUploadSample: hasUploadSample ?? this.hasUploadSample,

      activeFps: activeFps ?? this.activeFps,
      cpuUsage: cpuUsage ?? this.cpuUsage,
      memoryUsage: memoryUsage ?? this.memoryUsage,
      averageFrameTimeMs: averageFrameTimeMs ?? this.averageFrameTimeMs,
      renderTotalFrames: renderTotalFrames ?? this.renderTotalFrames,
      renderSkippedFrames: renderSkippedFrames ?? this.renderSkippedFrames,
      outputTotalFrames: outputTotalFrames ?? this.outputTotalFrames,
      outputSkippedFrames: outputSkippedFrames ?? this.outputSkippedFrames,
      isStreaming: isStreaming ?? this.isStreaming,
      streamTimecodeSeconds:
          streamTimecodeSeconds ?? this.streamTimecodeSeconds,
      uploadBytesPerSecond: uploadBytesPerSecond ?? this.uploadBytesPerSecond,
      uploadedBytes: uploadedBytes ?? this.uploadedBytes,
      droppedFrames: droppedFrames ?? this.droppedFrames,
      totalStreamFrames: totalStreamFrames ?? this.totalStreamFrames,
      isRecording: isRecording ?? this.isRecording,
      isRecordingPaused: isRecordingPaused ?? this.isRecordingPaused,
      recordTimecodeSeconds:
          recordTimecodeSeconds ?? this.recordTimecodeSeconds,
      isReplayBufferActive: isReplayBufferActive ?? this.isReplayBufferActive,
      studioModeEnabled: studioModeEnabled ?? this.studioModeEnabled,
      currentProgramScene: currentProgramScene ?? this.currentProgramScene,
      currentPreviewScene: currentPreviewScene ?? this.currentPreviewScene,
    );
  }
}
