import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../api.dart';
import '../offline_check.dart';
import '../theme.dart';
import 'login_screen.dart';
import 'password_screens.dart';

class ScanScreen extends StatefulWidget {
  final StationApi api;
  const ScanScreen({super.key, required this.api});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _checking = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<ScanResult> _verify(String token) async {
    try {
      return await widget.api.scan(token);
    } on ApiException catch (e) {
      if (!e.network) rethrow;
      // No internet: fall back to the signature check with the cached key.
      final key = await widget.api.cachedPublicKey();
      if (key == null) {
        throw const ApiException(
            'No internet and no saved public key. Sign in once while online.');
      }
      return checkOffline(token, key);
    }
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_checking) return;
    final raw = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.isEmpty) return;
    _checking = true;
    await _controller.stop();

    ScanResult? result;
    String? error;
    try {
      result = await _verify(raw);
    } on ApiException catch (e) {
      if (e.unauthorized) {
        _signOut();
        return;
      }
      error = e.message;
    }

    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ResultScreen(api: widget.api, result: result, error: error),
    ));
    if (!mounted) return;
    _checking = false;
    await _controller.start();
  }

  void _signOut() {
    widget.api.signOut();
    Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => LoginScreen(api: widget.api)));
  }

  Future<void> _changePassword() async {
    final r = await Navigator.push<Object>(
      context,
      MaterialPageRoute(builder: (_) => ChangePasswordScreen(api: widget.api)),
    );
    if (!mounted) return;
    if (r == 'expired') {
      _signOut();
    } else if (r == true) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your password was changed.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.api.staffName ?? 'Scan tickets'),
        actions: [
          IconButton(
            tooltip: 'Torch',
            icon: const Icon(Icons.flashlight_on_outlined),
            onPressed: () => _controller.toggleTorch(),
          ),
          IconButton(
            tooltip: 'Refresh offline key',
            icon: const Icon(Icons.vpn_key_outlined),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await widget.api.refreshPublicKey();
                messenger.showSnackBar(const SnackBar(content: Text('Offline key updated')));
              } on ApiException catch (e) {
                messenger.showSnackBar(SnackBar(content: Text(e.message)));
              }
            },
          ),
          IconButton(
            tooltip: 'Change password',
            icon: const Icon(Icons.lock_reset_rounded),
            onPressed: _changePassword,
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: _signOut,
          ),
        ],
      ),
      body: Stack(children: [
        MobileScanner(controller: _controller, onDetect: _onDetect),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            color: Colors.black54,
            padding: const EdgeInsets.all(14),
            child: const Text('Point the camera at the passenger’s QR code',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
          ),
        ),
      ]),
    );
  }
}

class ResultScreen extends StatefulWidget {
  final StationApi api;
  final ScanResult? result;
  final String? error;
  const ResultScreen({super.key, required this.api, this.result, this.error});

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  JourneyState? _journey;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _journey = widget.result?.journey;
  }

  /// Start and End can only be recorded for a valid ticket checked online (the server keeps the order).
  bool get _canRecord {
    final r = widget.result;
    return r != null && r.isValid && !r.offline && r.ticketId != null && _journey != null;
  }

  Future<void> _record(String kind) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final j = await widget.api.checkIn(widget.result!.ticketId!, kind);
      if (!mounted) return;
      setState(() => _journey = j);
      messenger.showSnackBar(SnackBar(content: Text(kind == 'start' ? 'Start recorded.' : 'End recorded.')));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _hint() {
    final j = _journey!;
    if (j.next == 'start') {
      return j.tripsDone == 0
          ? 'Is this the passenger’s start station?'
          : 'Journey ${j.tripsDone} done. Start the next one here?';
    }
    if (j.next == 'end') return 'Journey ${j.trip} started. Record the end at the last station.';
    return 'All ${j.maxTrips} journeys of today are recorded.';
  }

  Widget _journeyButtons(Color color) {
    final next = _journey!.next;
    final note = _journey!.stationNote; // this station does not fit the ticket's route
    final allowed = note == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(note ?? _hint(),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.deepViolet,
                disabledBackgroundColor: Colors.white24,
                disabledForegroundColor: Colors.white54),
            onPressed: allowed && !_busy && next == 'start' ? () => _record('start') : null,
            child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12), child: Text('Start station')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.deepViolet,
                disabledBackgroundColor: Colors.white24,
                disabledForegroundColor: Colors.white54),
            onPressed: allowed && !_busy && next == 'end' ? () => _record('end') : null,
            child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 12), child: Text('End station')),
          ),
        ),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final r = widget.result;
    final error = widget.error;
    final Color color;
    final IconData icon;
    final String title;
    if (r == null) {
      color = Colors.orange.shade800;
      icon = Icons.error_outline;
      title = 'Could not check';
    } else if (r.isValid) {
      color = AppColors.green;
      icon = Icons.check_circle_rounded;
      title = 'VALID';
    } else {
      color = AppColors.red;
      icon = Icons.cancel_rounded;
      title = r.result.toUpperCase();
    }

    return Scaffold(
      backgroundColor: color,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 16),
            Icon(icon, color: Colors.white, size: 96),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(r?.message ?? error ?? '',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 20),
            if (r != null && r.holderName != null)
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      if (r.photoPath != null && !r.offline) _Photo(api: api, path: r.photoPath!),
                      const SizedBox(height: 8),
                      Text(r.holderName!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Text('${r.fromStation} → ${r.toStation}', style: const TextStyle(fontSize: 16)),
                      Text('${r.ticketClass} class'),
                      Text('Valid ${r.validFrom} to ${r.validTo}'),
                      if (r.offline)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('OFFLINE CHECK: no photo, revocation not checked',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.w700)),
                        ),
                    ]),
                  ),
                ),
              )
            else
              const Spacer(),
            const SizedBox(height: 12),
            if (_canRecord) ...[
              _journeyButtons(color),
              const SizedBox(height: 12),
            ] else if (r != null && r.isValid && r.offline)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('Start and End need an internet connection.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: color),
              onPressed: () => Navigator.pop(context),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('Scan next', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  final StationApi api;
  final String path;
  const _Photo({required this.api, required this.path});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: api.photo(path),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox(height: 140, child: Center(child: CircularProgressIndicator()));
        }
        final bytes = snap.data;
        if (bytes == null) return const SizedBox.shrink();
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(bytes, height: 180, fit: BoxFit.cover),
        );
      },
    );
  }
}
