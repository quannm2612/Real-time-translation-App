import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/l10n.dart';
import '../link/protocol.dart';
import '../ui/kovi_theme.dart';

/// Quét mã QR trên máy chủ. Trả về PairingInfo qua Navigator.pop.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  bool _done = false;
  String? _hint;

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final info = PairingInfo.fromQr(barcode.rawValue);
      if (info != null) {
        _done = true;
        Navigator.of(context).pop(info);
        return;
      }
    }
    setState(() => _hint = tr('Đây không phải mã QR của KoVi Talk (hoặc là mã của phiên bản cũ).', 'KoVi Talk QR 코드가 아니에요 (또는 이전 버전의 코드예요).'));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        titleTextStyle: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
        title: Text(tr('Quét mã QR', 'QR 코드 스캔')),
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final side = (box.biggest.shortestSide * 0.68).clamp(180.0, 320.0);
          return Stack(
            children: [
              Positioned.fill(child: MobileScanner(onDetect: _onDetect)),
              // Khung ngắm: chỉ cho người dùng biết đặt mã vào đâu (không cản việc quét)
              IgnorePointer(
                child: Center(
                  child: Container(
                    width: side,
                    height: side,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.xl),
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(color: Color(0x88000000), spreadRadius: 2000)],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: Gap.xl,
                right: Gap.xl,
                top: Gap.xl,
                child: Text(
                  tr('Hướng camera vào mã QR trên màn hình máy chủ', '호스트 화면의 QR 코드를 비춰 주세요'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.45, fontWeight: FontWeight.w600),
                ),
              ),
              if (_hint != null)
                Positioned(
                  left: Gap.lg,
                  right: Gap.lg,
                  bottom: Gap.xxl,
                  child: Material(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(Radii.md),
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.md),
                      child: Row(
                        children: [
                          Icon(Icons.qr_code_2, color: cs.onErrorContainer),
                          const SizedBox(width: Gap.md),
                          Expanded(child: Text(_hint!, style: TextStyle(color: cs.onErrorContainer))),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
