import 'package:flutter/material.dart';

/// Semantic categories for in-app SnackBar feedback.
enum AppFeedbackType { success, error, info }

/// Unified in-app notification helper that standardizes styling, durations,
/// mounted safety, and queue prevention across the application.
class AppFeedback {
  AppFeedback._();

  /// Optional global fallback key so feedback can still be shown if a local
  /// [BuildContext] is unmounted after async work completes.
  static final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static const Duration _shortDuration = Duration(milliseconds: 2800);
  static const Duration _longDuration = Duration(seconds: 4);

  /// Shows a floating, themed [SnackBar] for [message], replacing any
  /// currently visible [SnackBar] so rapid actions never queue stale alerts.
  static void show(
    BuildContext context, {
    required String message,
    AppFeedbackType type = AppFeedbackType.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    final hasAction = actionLabel != null && onAction != null;
    final resolvedDuration =
        duration ??
        ((type == AppFeedbackType.error || hasAction)
            ? _longDuration
            : _shortDuration);

    ScaffoldMessengerState? messenger;
    ThemeData? theme;

    if (context.mounted) {
      messenger =
          ScaffoldMessenger.maybeOf(context) ??
          scaffoldMessengerKey.currentState;
      theme = Theme.of(context);
    } else {
      messenger = scaffoldMessengerKey.currentState;
      final fallbackContext = messenger?.context;
      if (fallbackContext != null && fallbackContext.mounted) {
        theme = Theme.of(fallbackContext);
      }
    }

    if (messenger == null) return;

    final isDark = theme?.brightness == Brightness.dark;
    final colorScheme = theme?.colorScheme;

    final (
      IconData icon,
      Color backgroundColor,
      Color foregroundColor,
      Color iconColor,
    ) = switch (type) {
      AppFeedbackType.success => (
        Icons.check_circle_outline,
        isDark ? const Color(0xFF1F6F3D) : const Color(0xFF1B7A43),
        Colors.white,
        Colors.white,
      ),
      AppFeedbackType.error => (
        Icons.error_outline,
        colorScheme?.error ?? Colors.red.shade700,
        colorScheme?.onError ?? Colors.white,
        colorScheme?.onError ?? Colors.white,
      ),
      AppFeedbackType.info => (
        Icons.info_outline,
        isDark ? const Color(0xFF262626) : const Color(0xFF222222),
        Colors.white,
        const Color(0xFFFFB020),
      ),
    };

    final snackBar = SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: resolvedDuration,
      backgroundColor: backgroundColor,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      content: Row(
        children: [
          Icon(icon, color: iconColor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: foregroundColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
      action: hasAction
          ? SnackBarAction(
              label: actionLabel,
              textColor: foregroundColor,
              onPressed: onAction,
            )
          : null,
    );

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  /// Convenience helper for success feedback.
  static void success(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      context,
      message: message,
      type: AppFeedbackType.success,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  /// Convenience helper for error feedback.
  static void error(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      context,
      message: message,
      type: AppFeedbackType.error,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  /// Convenience helper for informational or warning feedback.
  static void info(
    BuildContext context,
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      context,
      message: message,
      type: AppFeedbackType.info,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }
}
