import 'package:flutter/material.dart';

// Rides along so login_screen.dart needs one import, not two.
export '../../services/fork/home_server.dart';

/// Takes the place of the address field when the login screen signs in to
/// the private server. It never names the address, not even in an error.
class ForkPrivateServerHeader extends StatelessWidget {
  const ForkPrivateServerHeader({
    super.key,
    required this.unreachable,
    required this.checking,
    required this.onRetry,
  });

  final bool unreachable;

  /// A check is running, which disables Try again.
  final bool checking;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.lock_outline_rounded, size: 20, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Private server',
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Invite only. Sign in with your account.',
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (unreachable) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
            decoration: BoxDecoration(
              color: cs.error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: cs.error.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_off_rounded, size: 18, color: cs.error),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "Can't reach the server",
                    style: tt.bodySmall?.copyWith(color: cs.error),
                  ),
                ),
                TextButton(
                  key: const Key('fork-private-server-retry'),
                  onPressed: checking ? null : onRetry,
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  child: Text(checking ? 'Trying...' : 'Try again'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// The link under the sign-in card between the private server and the form
/// that asks for an address.
class ForkPrivateServerLink extends StatelessWidget {
  const ForkPrivateServerLink({
    super.key,
    required this.private,
    required this.onTap,
  });

  final bool private;

  /// Null while signing in, which disables the link.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Center(
        child: TextButton(
          key: const Key('fork-private-server-link'),
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(
              context,
            ).colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
            textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
              decoration: TextDecoration.underline,
            ),
          ),
          child: Text(
            private ? 'Use another server' : 'Back to private server',
          ),
        ),
      ),
    );
  }
}
