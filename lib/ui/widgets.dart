/// Các khối giao diện dùng chung: dải thông báo, tiêu đề mục, nhãn trạng thái.
library;

import 'package:flutter/material.dart';

import 'kovi_theme.dart';

enum NoticeLevel { info, success, warning, error }

/// Một hành động trên dải thông báo.
class NoticeAction {
  final String label;
  final VoidCallback onPressed;
  final bool primary;

  const NoticeAction(this.label, this.onPressed, {this.primary = false});
}

/// Dải thông báo thống nhất: biểu tượng + tiêu đề ngắn + (chi tiết) + nút hành động.
/// Màu theo mức độ, nhưng luôn có biểu tượng và chữ (không chỉ dựa vào màu).
class Notice extends StatelessWidget {
  final NoticeLevel level;
  final IconData? icon;
  final String title;
  final String? body;
  final List<NoticeAction> actions;
  final VoidCallback? onTap;
  final bool dense;

  /// Giới hạn số dòng của tiêu đề (null = không giới hạn). Lỗi dài: rút gọn, bấm để xem đủ.
  final int? maxLines;

  const Notice({
    super.key,
    required this.level,
    required this.title,
    this.icon,
    this.body,
    this.actions = const [],
    this.onTap,
    this.dense = false,
    this.maxLines,
  });

  static (Color bg, Color fg, Color accent, IconData icon) palette(BuildContext context, NoticeLevel level) {
    final k = KoviColors.of(context);
    final cs = Theme.of(context).colorScheme;
    return switch (level) {
      NoticeLevel.info => (k.infoContainer, k.onInfoContainer, k.info, Icons.info_outline),
      NoticeLevel.success => (k.successContainer, k.onSuccessContainer, k.success, Icons.check_circle_outline),
      NoticeLevel.warning => (k.warningContainer, k.onWarningContainer, k.warning, Icons.warning_amber_rounded),
      NoticeLevel.error => (cs.errorContainer, cs.onErrorContainer, cs.error, Icons.error_outline),
    };
  }

  /// Dải gọn có đúng một nút → nút nằm cùng dòng.
  bool get inline => dense && actions.length == 1;

  static Widget _button(NoticeAction a, Color bg, Color fg, Color accent) => a.primary
      ? FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: bg),
          onPressed: a.onPressed,
          child: Text(a.label),
        )
      : TextButton(
          style: TextButton.styleFrom(foregroundColor: fg, backgroundColor: fg.withValues(alpha: 0.08)),
          onPressed: a.onPressed,
          child: Text(a.label),
        );

  @override
  Widget build(BuildContext context) {
    final (bg, fg, accent, defaultIcon) = palette(context, level);
    final content = Padding(
      padding: EdgeInsets.fromLTRB(Gap.md, dense ? Gap.sm : Gap.md, Gap.md, dense ? Gap.sm : Gap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: inline ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: ExcludeSemantics(child: Icon(icon ?? defaultIcon, color: accent, size: 22)),
              ),
              const SizedBox(width: Gap.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LimitedText(title,
                        maxLines: maxLines,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15, height: 1.3)),
                    if (body != null && body!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(body!, style: TextStyle(color: fg, fontSize: 13.5, height: 1.4)),
                      ),
                  ],
                ),
              ),
              if (onTap != null && actions.isEmpty)
                ExcludeSemantics(child: Icon(Icons.chevron_right, color: fg)),
              if (inline) ...[
                const SizedBox(width: Gap.sm),
                _button(actions.first, bg, fg, accent),
              ],
            ],
          ),
          if (actions.isNotEmpty && !inline)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: Gap.sm,
                runSpacing: Gap.xs,
                children: [for (final a in actions) _button(a, bg, fg, accent)],
              ),
            ),
        ],
      ),
    );
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(Radii.md),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

/// Tiêu đề một nhóm (cài đặt, chẩn đoán…): biểu tượng + chữ đậm + mô tả ngắn.
class SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;

  const SectionHeader({super.key, required this.icon, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xl, Gap.xs, Gap.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 22, color: cs.primary)),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: cs.onSurface)),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: TextStyle(fontSize: 13.5, height: 1.4, color: cs.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Nhãn trạng thái dạng viên thuốc: chấm màu + chữ.
/// Chữ có giới hạn số dòng, tính RIÊNG cho từng tiếng: hiện cả Việt lẫn Hàn (mỗi tiếng một dòng) mà câu tiếng Việt dài
/// thì chỉ câu đó bị rút gọn, không che mất câu tiếng Hàn phía dưới.
class LimitedText extends StatelessWidget {
  final String text;
  final int? maxLines;
  final TextStyle style;

  const LimitedText(this.text, {super.key, required this.maxLines, required this.style});

  @override
  Widget build(BuildContext context) {
    if (maxLines == null) return Text(text, style: style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in text.split('\n'))
          Text(line, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style),
      ],
    );
  }
}

class StatusPill extends StatelessWidget {
  final NoticeLevel level;
  final String text;
  final bool busy;

  const StatusPill({super.key, required this.level, required this.text, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final (bg, fg, accent, _) = Notice.palette(context, level);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: 6),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: busy
                ? SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                : Container(width: 10, height: 10, decoration: BoxDecoration(color: accent, shape: BoxShape.circle)),
          ),
          const SizedBox(width: Gap.sm),
          Flexible(
            child: LimitedText(text,
                maxLines: text.contains('\n') ? 1 : 2,
                style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

/// Thẻ lựa chọn. [large]: thẻ điều hướng (có mũi tên); ngược lại là lựa chọn một trong nhiều ([selected]).
class ChoiceCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  /// Dòng phụ in đậm (ví dụ người cầm máy nói tiếng gì).
  final String? note;
  final bool selected;
  final bool large;
  final VoidCallback onTap;

  const ChoiceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.note,
    this.selected = false,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurface;
    final sub = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: large ? null : true,
      checked: large ? null : selected,
      child: Material(
        color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(large ? Radii.xl : Radii.lg),
          side: BorderSide(color: selected ? cs.primary : cs.outlineVariant, width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: Gap.lg, vertical: large ? Gap.xl : Gap.md),
            child: Row(
              children: [
                ExcludeSemantics(child: Icon(icon, size: large ? 34 : 26, color: cs.primary)),
                const SizedBox(width: Gap.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(fontSize: large ? 19 : 16.5, fontWeight: FontWeight.w700, color: fg)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: TextStyle(fontSize: 14, height: 1.4, color: sub)),
                      if (note != null) ...[
                        const SizedBox(height: Gap.xs),
                        Text(note!,
                            style: TextStyle(fontSize: 14, height: 1.4, fontWeight: FontWeight.w600, color: fg)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: Gap.sm),
                ExcludeSemantics(
                  child: large
                      ? Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant)
                      : Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                          color: selected ? cs.primary : cs.outline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Một việc cần chuẩn bị mà app tự kiểm tra được: xong (xanh) / chưa (vàng, bấm để làm).
class CheckRow extends StatelessWidget {
  final bool done;
  final String title;
  final String detail;
  final VoidCallback? onTap;

  const CheckRow({super.key, required this.done, required this.title, required this.detail, this.onTap});

  @override
  Widget build(BuildContext context) => Notice(
        level: done ? NoticeLevel.success : NoticeLevel.warning,
        title: title,
        body: detail,
        onTap: onTap,
      );
}

/// Việc app không kiểm tra được: chỉ nhắc, kèm nút mở đúng chỗ (nếu có).
class ReminderRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  const ReminderRow({super.key, required this.icon, required this.text, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          ExcludeSemantics(child: Icon(icon, size: 24, color: cs.primary)),
          const SizedBox(width: Gap.md),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16, height: 1.4))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}
