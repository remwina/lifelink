import 'package:flutter/material.dart';

class AppStatusBanner extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const AppStatusBanner({super.key, required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: onRetry == null
          ? colors.secondaryContainer
          : colors.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                onRetry == null
                    ? Icons.science_outlined
                    : Icons.cloud_off_rounded,
                size: 18,
                color: onRetry == null
                    ? colors.onSecondaryContainer
                    : colors.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    color: onRetry == null
                        ? colors.onSecondaryContainer
                        : colors.onErrorContainer,
                  ),
                ),
              ),
              if (onRetry != null)
                TextButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    );
  }
}
