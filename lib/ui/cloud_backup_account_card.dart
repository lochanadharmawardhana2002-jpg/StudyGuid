import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/cloud_backup_service.dart';
import '../state/app_state.dart';

class CloudBackupAccountCard extends StatefulWidget {
  const CloudBackupAccountCard({super.key});

  @override
  State<CloudBackupAccountCard> createState() => _CloudBackupAccountCardState();
}

class _CloudBackupAccountCardState extends State<CloudBackupAccountCard> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creatingAccount = false;
  bool _authBusy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final user = state.currentUser;
    final working = state.isBackingUp || state.isRestoring;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  user == null ? Icons.cloud_off_outlined : Icons.cloud_done,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    user == null ? 'Not signed in' : 'Signed in',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (state.firebaseInitializationError != null)
              Text(
                'Firebase is unavailable. Local study data remains available. '
                '${state.firebaseInitializationError}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else if (user == null)
              _buildSignInForm(state)
            else ...[
              Text(user.email ?? user.uid),
              const SizedBox(height: 4),
              Text(
                state.lastBackupAt == null
                    ? 'Last backup: no cloud backup yet'
                    : 'Last backup: ${DateFormat.yMMMd().add_jm().format(state.lastBackupAt!.toLocal())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Text(
                'Each Firestore backup includes up to '
                '${CloudBackupService.maxAttachmentMiB} MiB of files and images combined. '
                'Restoring replaces the study records on this device.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: working ? null : () => _backup(state),
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('Backup Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: working ? null : () => _chooseBackup(state),
                    icon: const Icon(Icons.settings_backup_restore),
                    label: const Text('Restore Backup'),
                  ),
                  TextButton.icon(
                    onPressed: working ? null : () => _signOut(state),
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                ],
              ),
              if (state.backups.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  'Available backups',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final backup in state.backups.take(3))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.cloud_done_outlined),
                    title: Text(
                      DateFormat.yMMMd().add_jm().format(
                        backup.createdAt.toLocal(),
                      ),
                    ),
                    trailing: TextButton(
                      onPressed: working
                          ? null
                          : () => _confirmAndRestore(state, backup.id),
                      child: const Text('Restore'),
                    ),
                  ),
              ],
            ],
            if (working) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: state.cloudProgress),
            ],
            if (state.cloudMessage.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                state.cloudMessage,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSignInForm(AppState state) => Form(
    key: _formKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Sign in to upload an explicit cloud backup. StudyGrid continues '
          'working locally while you are offline.',
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(
            labelText: 'Email',
            prefixIcon: Icon(Icons.email_outlined),
          ),
          validator: (value) => value == null || !value.contains('@')
              ? 'Enter a valid email address.'
              : null,
        ),
        const SizedBox(height: 10),
        TextFormField(
          controller: _password,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(
            labelText: 'Password',
            prefixIcon: Icon(Icons.lock_outline),
          ),
          validator: (value) {
            if (value == null || value.isEmpty) return 'Enter your password.';
            if (_creatingAccount && value.length < 6) {
              return 'Use at least 6 characters.';
            }
            return null;
          },
          onFieldSubmitted: (_) => _authenticate(state),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          children: [
            FilledButton(
              onPressed: _authBusy ? null : () => _authenticate(state),
              child: Text(_creatingAccount ? 'Create account' : 'Sign in'),
            ),
            TextButton(
              onPressed: _authBusy
                  ? null
                  : () => setState(() => _creatingAccount = !_creatingAccount),
              child: Text(
                _creatingAccount
                    ? 'I already have an account'
                    : 'Create account',
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _authenticate(AppState state) async {
    if (_authBusy || !_formKey.currentState!.validate()) return;
    setState(() => _authBusy = true);
    try {
      if (_creatingAccount) {
        await state.signUp(_email.text, _password.text);
      } else {
        await state.signIn(_email.text, _password.text);
      }
      if (mounted) {
        _password.clear();
        _creatingAccount = false;
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) _showMessage(friendlyAuthErrorMessage(error));
    } on PlatformException catch (error, stackTrace) {
      debugPrint('[StudyGridAuth] PlatformException');
      debugPrint('[StudyGridAuth] code=${error.code}');
      debugPrint('[StudyGridAuth] message=${error.message ?? '(none)'}');
      debugPrint('[StudyGridAuth] plugin=(not provided by PlatformException)');
      debugPrint('[StudyGridAuth] details=${error.details ?? '(none)'}');
      debugPrint('[StudyGridAuth] exception=$error');
      debugPrintStack(
        label: '[StudyGridAuth] stack trace',
        stackTrace: stackTrace,
      );
      if (mounted) {
        _showMessage(
          'The platform authentication service failed (${error.code}). '
          'Check the VS Code Debug Console for details.',
        );
      }
    } catch (error, stackTrace) {
      debugPrint('[StudyGridAuth] Unexpected authentication exception');
      debugPrint('[StudyGridAuth] type=${error.runtimeType}');
      debugPrint('[StudyGridAuth] code=(not provided by this exception)');
      debugPrint('[StudyGridAuth] message=$error');
      debugPrint('[StudyGridAuth] plugin=(not available for this exception)');
      debugPrintStack(
        label: '[StudyGridAuth] stack trace',
        stackTrace: stackTrace,
      );
      if (mounted) {
        _showMessage(
          'An unexpected authentication error occurred. Check the VS Code '
          'Debug Console for details.',
        );
      }
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  Future<void> _signOut(AppState state) async {
    try {
      await state.signOut();
    } catch (error) {
      if (mounted) _showMessage('Could not sign out: $error');
    }
  }

  Future<void> _backup(AppState state) async {
    try {
      // Upload is explicit; creating a backup never removes local records.
      await state.backupNow();
      if (mounted) _showMessage('Cloud backup completed.');
    } catch (error) {
      if (mounted) _showMessage('Backup failed. Local data was kept: $error');
    }
  }

  Future<void> _chooseBackup(AppState state) async {
    try {
      await state.refreshBackups();
    } catch (error) {
      if (mounted) _showMessage('Could not list cloud backups: $error');
      return;
    }
    if (!mounted) return;
    if (state.backups.isEmpty) {
      _showMessage('No completed cloud backups are available.');
      return;
    }
    final backupId = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Choose a backup'),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final backup in state.backups)
                ListTile(
                  leading: const Icon(Icons.cloud_done_outlined),
                  title: Text(
                    DateFormat.yMMMd().add_jm().format(
                      backup.createdAt.toLocal(),
                    ),
                  ),
                  onTap: () => Navigator.pop(dialogContext, backup.id),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (backupId != null && mounted) {
      await _confirmAndRestore(state, backupId);
    }
  }

  Future<void> _confirmAndRestore(AppState state, String backupId) async {
    // Restoring replaces local records, so require a separate confirmation.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: const Text(
          'This replaces the courses, subjects, notes, materials, and events '
          'currently stored on this device. Continue only if that is what you '
          'want. The cloud backup itself will not be changed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await state.restoreBackup(backupId);
      if (mounted) _showMessage('Backup restored to this device.');
    } catch (error) {
      if (mounted) {
        _showMessage('Restore failed: $error');
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}
