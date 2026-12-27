import 'package:material_ui/material_ui.dart';

class WelcomeDialog extends StatelessWidget {
  const WelcomeDialog({super.key});

  @override
  Widget build(BuildContext context) {
    void finish() => Navigator.of(context).pop();
    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 18),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xffdef5ff), Colors.white],
                    ),
                  ),
                  child: const Column(
                    children: [
                      CustomPaint(
                        size: Size.square(68),
                        painter: NotebookMark(),
                      ),
                      SizedBox(height: 16),
                      Text(
                        '欢迎使用小蓝记账',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Color(0xff123552),
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        '无需注册，离线也能记账',
                        style: TextStyle(
                          color: Color(0xff45647c),
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
                  child: Column(
                    children: [
                      const _Hint(
                        Icons.phone_android_rounded,
                        '账单默认只保存在这台手机上，联网也不会自动上传。',
                      ),
                      const _Hint(
                        Icons.lock_outline_rounded,
                        '开启云同步或使用 AI 识别时，会单独征求你的同意。',
                      ),
                      const _Hint(
                        Icons.info_outline_rounded,
                        '卸载或清除数据前，请先备份本机账单，以免丢失。',
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xffe8f6ff),
                                foregroundColor: const Color(0xff126296),
                                minimumSize: const Size(0, 48),
                              ),
                              onPressed: finish,
                              child: const Text('明白'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xff057db9),
                                minimumSize: const Size(0, 48),
                              ),
                              onPressed: finish,
                              child: const Text('好的'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Hint(this.icon, this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, color: const Color(0xff078ac8), size: 21),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              height: 1.55,
              fontSize: 14,
              color: Color(0xff304c62),
            ),
          ),
        ),
      ],
    ),
  );
}

class NotebookMark extends CustomPainter {
  const NotebookMark();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    final paint = Paint()..color = const Color(0xff39b9fa);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 64, 64),
        const Radius.circular(16),
      ),
      paint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(14, 11, 36, 42),
        const Radius.circular(7),
      ),
      paint..color = Colors.white,
    );
    canvas.drawPath(
      Path()
        ..moveTo(35, 11)
        ..lineTo(44, 11)
        ..lineTo(44, 26)
        ..lineTo(39.5, 23)
        ..lineTo(35, 26)
        ..close(),
      paint..color = const Color(0xffffbe43),
    );
    canvas.drawPath(
      Path()
        ..moveTo(23, 35)
        ..quadraticBezierTo(32, 47, 41, 35),
      paint
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4
        ..color = const Color(0xff119de6),
    );
  }

  @override
  bool shouldRepaint(NotebookMark oldDelegate) => false;
}
