import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../core/i18n.dart';
import '../core/sync.dart';

/// Sync-code QR dialog: the code is generated offline on this
/// device. There is no in-app scanner (no camera permission),
/// so the hint says plainly: scan with the other device's
/// camera, copy the text, paste-import in Earstash there.
/// When the library is too big for a scannable QR, this shows
/// no fake QR — it says so and offers copy/paste instead.
Future<void> showSyncQrDialog(BuildContext context, SyncQrPayload payload) {
  return showDialog<void>(
    context: context,
    builder: (c) {
      final image = payload.image;
      final side = math.min(340.0, MediaQuery.sizeOf(c).width - 96);
      return AlertDialog(
        title: Text(L.t('sync_qr_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (image != null) ...[
                Center(
                  child: SyncQrView(image: image, side: side),
                ),
                const SizedBox(height: 12),
                Text(L.t('sync_qr_hint')),
                if (payload.compact) ...[
                  const SizedBox(height: 8),
                  Text(L.t('sync_qr_compact')),
                ],
              ] else
                Text(
                  L
                      .t('sync_qr_too_long')
                      .replaceAll('{n}', '${payload.code.length}'),
                ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy_outlined),
            label: Text(L.t('sync_export')),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: payload.fullCode));
              if (c.mounted) {
                ScaffoldMessenger.of(c)
                    .showSnackBar(SnackBar(content: Text(L.t('sync_copied'))));
              }
            },
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: Text(L.t('confirm')),
          ),
        ],
      );
    },
  );
}

/// Black-on-white QR with the standard 4-module quiet zone,
/// always light regardless of app theme (scanners need the
/// contrast; a dark-theme inverted QR often fails to read).
class SyncQrView extends StatelessWidget {
  const SyncQrView({super.key, required this.image, required this.side});

  final QrImage image;
  final double side;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: L.t('sync_qr_title'),
      child: Container(
        width: side,
        height: side,
        color: Colors.white,
        child: CustomPaint(painter: _SyncQrPainter(image)),
      ),
    );
  }
}

class _SyncQrPainter extends CustomPainter {
  _SyncQrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    const quiet = 4;
    final modules = image.moduleCount + quiet * 2;
    final cell = size.width / modules;
    final paint = Paint()..color = Colors.black;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (!image.isDark(row, col)) continue;
        // Slight overlap avoids hairline gaps at fractional
        // cell sizes, which can break camera decoding.
        canvas.drawRect(
          Rect.fromLTWH(
            (col + quiet) * cell,
            (row + quiet) * cell,
            cell + 0.5,
            cell + 0.5,
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_SyncQrPainter old) => old.image != image;
}
