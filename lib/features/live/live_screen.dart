import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_services.dart';
import '../../domain/models.dart';
import '../../services/camera_frame_grabber.dart';
import '../../services/contracts.dart';
import '../history/history_screen.dart';
import '../settings/settings_screen.dart';
import 'live_session_controller.dart';
import 'live_view_model.dart';

/// Full-screen camera with a hands-free live session on top.
class LiveScreen extends StatefulWidget {
  const LiveScreen({
    super.key,
    required this.services,
    required this.settings,
    this.onSettingsChanged,
  });

  final AppServices services;
  final AppSettings settings;

  /// Called when the user changed settings in [SettingsScreen].
  final ValueChanged<AppSettings>? onSettingsChanged;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

/// Forwards to whichever camera is currently active, so the controller can
/// outlive a camera dispose/re-init cycle (app pause/resume).
class _CurrentCameraGrabber implements FrameGrabber {
  _CurrentCameraGrabber(this._grabber);

  final FrameGrabber? Function() _grabber;

  @override
  Future<Uint8List> captureFrame() {
    final g = _grabber();
    if (g == null) return Future.error(StateError('Camera not ready'));
    return g.captureFrame();
  }
}

class _LiveScreenState extends State<LiveScreen> with WidgetsBindingObserver {
  static const _imageLimit = LiveSessionController.maxAttachments;

  CameraController? _camera;
  CameraFrameGrabber? _grabber;
  String? _cameraError;
  int _cameraGen = 0;

  LiveSessionController? _controller;
  int _controllerGen = 0;
  bool _pickingImage = false;
  bool _showingError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initCamera());
    unawaited(_buildController());
  }

  @override
  void didUpdateWidget(LiveScreen old) {
    super.didUpdateWidget(old);
    if (needsNewController(old.settings, widget.settings)) {
      unawaited(_buildController());
    } else {
      _controller?.speakReplies = widget.settings.speakReplies;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraGen++;
    _controllerGen++;
    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();
    _camera?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The gallery picker pauses the app; that must not end the call.
    if (_pickingImage) return;
    if (state == AppLifecycleState.paused) {
      unawaited(_onPause());
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      unawaited(_initCamera());
    }
  }

  Future<void> _onPause() async {
    _cameraGen++;
    await _controller?.stop();
    final camera = _camera;
    _camera = null;
    _grabber = null;
    if (mounted) setState(() {});
    await camera?.dispose();
  }

  Future<void> _initCamera() async {
    final gen = ++_cameraGen;
    CameraController? camera;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('none', 'No camera found');
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      camera = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await camera.initialize();
      if (!mounted || gen != _cameraGen) {
        await camera.dispose();
        return;
      }
      setState(() {
        _camera = camera;
        _grabber = CameraFrameGrabber(camera!);
        _cameraError = null;
      });
    } catch (_) {
      await camera?.dispose();
      if (!mounted || gen != _cameraGen) return;
      setState(() => _cameraError = "Couldn't open the camera.");
    }
  }

  Future<void> _buildController() async {
    final gen = ++_controllerGen;
    final s = widget.services;
    final settings = widget.settings;
    final vlm = await s.createVlm();
    final stt = await s.createStt(settings.sttEngine);
    final vad = await s.createVad();
    if (!mounted || gen != _controllerGen) return;
    final old = _controller;
    old?.removeListener(_onControllerChanged);
    final controller = LiveSessionController(
      vlm: vlm,
      stt: stt,
      vad: vad,
      mic: s.audio,
      tts: s.tts,
      frames: _CurrentCameraGrabber(() => _grabber),
      history: s.history,
      location: settings.locationEnabled ? s.location : null,
      speakReplies: settings.speakReplies,
      saveImage: s.saveImage,
      prepareAttachment: (bytes) => compute(downscaleImage, bytes),
    )..addListener(_onControllerChanged);
    setState(() => _controller = controller);
    old?.dispose();
  }

  void _onControllerChanged() {
    final error = _controller?.error;
    if (error == null || _showingError || !mounted) return;
    _showingError = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      _controller?.clearError();
      _showingError = false;
    });
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleCall(LiveSessionController c) async {
    if (isCallActive(c.phase)) {
      await c.stop();
    } else {
      if (_camera == null) {
        _toast(_cameraError ?? 'Camera is not ready yet.');
        return;
      }
      await c.start();
    }
  }

  Future<void> _addImages(LiveSessionController c) async {
    if (!isCallActive(c.phase)) {
      _toast('Start the call first to add images.');
      return;
    }
    _pickingImage = true;
    try {
      final files = await ImagePicker().pickMultiImage(limit: _imageLimit);
      for (final f in files.take(_imageLimit)) {
        c.addAttachment(await f.readAsBytes());
      }
    } catch (_) {
      if (mounted) _toast("Couldn't load that image.");
    } finally {
      _pickingImage = false;
    }
  }

  Future<void> _typeQuestion(LiveSessionController c) async {
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _QuestionSheet(),
    );
    if (text == null || !mounted) return;
    if (!await c.askText(text) && mounted) {
      _toast('Start the call first, then type your question.');
    }
  }

  Future<void> _openHistory() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => HistoryScreen(history: widget.services.history),
    ),
  );

  Future<void> _openSettings() async {
    AppSettings? latest;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          settings: widget.services.settings,
          permissions: widget.services.permissions,
          models: widget.services.models,
          onChanged: (s) => latest = s,
        ),
      ),
    );
    final changed = latest;
    if (changed != null && mounted) widget.onSettingsChanged?.call(changed);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _CameraBackdrop(camera: _camera, error: _cameraError),
            SafeArea(
              child: controller == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) => _overlay(controller),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _overlay(LiveSessionController c) {
    final height = MediaQuery.sizeOf(context).height;
    final caption = captionFor(c.messages, c.partialReply);
    return Column(
      children: [
        _TopBar(onHistory: _openHistory, onSettings: _openSettings),
        _StatusPill(phase: c.phase),
        if (!c.micAvailable)
          const _Banner('Microphone unavailable — type your question'),
        const Spacer(),
        if (!caption.isEmpty)
          _CaptionScrim(maxHeight: height * 0.35, caption: caption),
        if (c.pendingAttachments.isNotEmpty)
          _AttachmentTray(
            images: c.pendingAttachments,
            onRemove: c.removeAttachment,
          ),
        _ControlBar(
          active: isCallActive(c.phase),
          onToggle: () => _toggleCall(c),
          onAddImage: () => _addImages(c),
          onType: () => _typeQuestion(c),
        ),
      ],
    );
  }
}

class _CameraBackdrop extends StatelessWidget {
  const _CameraBackdrop({required this.camera, required this.error});

  final CameraController? camera;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cam = camera;
    if (cam == null || !cam.value.isInitialized) {
      return Center(
        child: error == null
            ? const CircularProgressIndicator()
            : Text(error!, style: const TextStyle(color: Colors.white70)),
      );
    }
    final ar = cam.value.aspectRatio;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: 100 * ar,
          height: 100,
          child: ExcludeSemantics(child: CameraPreview(cam)),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onHistory, required this.onSettings});

  final VoidCallback onHistory;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        _RoundIconButton(
          icon: Icons.history,
          label: 'History',
          onPressed: onHistory,
        ),
        const SizedBox(width: 8),
        _RoundIconButton(
          icon: Icons.settings,
          label: 'Settings',
          onPressed: onSettings,
        ),
      ],
    ),
  );
}

/// 48dp translucent round icon button with a tooltip and semantics label.
class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    onPressed: onPressed,
    tooltip: label,
    icon: Icon(icon),
    style: IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: Colors.black54,
      foregroundColor: Colors.white,
    ),
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.phase});

  final LivePhase phase;

  @override
  Widget build(BuildContext context) {
    final label = phaseLabel(phase);
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (phase == LivePhase.listening) ...[
              const _PulseDot(),
              const SizedBox(width: 8),
            ] else if (phase == LivePhase.starting ||
                phase == LivePhase.transcribing ||
                phase == LivePhase.thinking) ...[
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pulsing mic indicator shown while listening.
class _PulseDot extends StatefulWidget {
  const _PulseDot();

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _anim.stop();
    } else if (!_anim.isAnimating) {
      _anim.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _anim,
    builder: (context, _) => SizedBox(
      width: 18,
      height: 18,
      child: Center(
        child: Container(
          width: 8 + 10 * _anim.value,
          height: 8 + 10 * _anim.value,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.greenAccent.withValues(alpha: 1 - 0.5 * _anim.value),
          ),
        ),
      ),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      margin: const EdgeInsets.only(top: 8, left: 16, right: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.orange.shade900.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
    ),
  );
}

class _CaptionScrim extends StatelessWidget {
  const _CaptionScrim({required this.maxHeight, required this.caption});

  final double maxHeight;
  final CaptionText caption;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: BoxConstraints(maxHeight: maxHeight),
    margin: const EdgeInsets.symmetric(horizontal: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(16),
    ),
    child: SingleChildScrollView(
      reverse: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (caption.user.isNotEmpty)
            Text(
              caption.user,
              style: const TextStyle(color: Colors.white60, fontSize: 14),
            ),
          if (caption.user.isNotEmpty && caption.reply.isNotEmpty)
            const SizedBox(height: 6),
          if (caption.reply.isNotEmpty)
            Text(
              caption.reply,
              style: const TextStyle(color: Colors.white, fontSize: 19),
            ),
        ],
      ),
    ),
  );
}

class _AttachmentTray extends StatelessWidget {
  const _AttachmentTray({required this.images, required this.onRemove});

  final List<Uint8List> images;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label:
        '${images.length} attached '
        '${images.length == 1 ? 'image' : 'images'}',
    child: Container(
      height: 84,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          Text(
            '${images.length}/${LiveSessionController.maxAttachments}',
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: images.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => SizedBox(
                width: 84,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        images[i],
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                      ),
                    ),
                    Positioned(
                      top: -8,
                      right: -8,
                      child: IconButton(
                        tooltip: 'Remove image ${i + 1}',
                        onPressed: () => onRemove(i),
                        icon: const CircleAvatar(
                          radius: 11,
                          backgroundColor: Colors.black87,
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.active,
    required this.onToggle,
    required this.onAddImage,
    required this.onType,
  });

  final bool active;
  final VoidCallback onToggle;
  final VoidCallback onAddImage;
  final VoidCallback onType;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundIconButton(
          icon: Icons.add_photo_alternate_outlined,
          label: 'Add image',
          onPressed: onAddImage,
        ),
        Semantics(
          button: true,
          label: active ? 'End call' : 'Start call',
          excludeSemantics: true,
          onTap: onToggle,
          child: SizedBox(
            width: 72,
            height: 72,
            child: FilledButton(
              onPressed: onToggle,
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
                backgroundColor: active
                    ? Colors.red.shade700
                    : Colors.green.shade600,
                foregroundColor: Colors.white,
              ),
              child: Icon(active ? Icons.call_end : Icons.call, size: 32),
            ),
          ),
        ),
        _RoundIconButton(
          icon: Icons.keyboard,
          label: 'Type a question',
          onPressed: onType,
        ),
      ],
    ),
  );
}

/// Bottom sheet with a text field; pops with the entered text.
class _QuestionSheet extends StatefulWidget {
  const _QuestionSheet();

  @override
  State<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<_QuestionSheet> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _text.text.trim();
    if (t.isNotEmpty) Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      0,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _text,
            autofocus: true,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'Ask a question',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          tooltip: 'Send',
          onPressed: _submit,
          icon: const Icon(Icons.send),
          style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        ),
      ],
    ),
  );
}
