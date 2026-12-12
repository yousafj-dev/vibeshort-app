import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:vibeshort/core/theme/app_theme.dart';
import 'package:vibeshort/services/auth_service.dart';
import 'package:vibeshort/services/firestore_service.dart';
import 'package:vibeshort/services/prefs_service.dart';
import 'package:vibeshort/widgets/main_shell.dart';

/// Login / Sign up screen (email + password).
/// Sign up also collects a display name and a username, and creates
/// the `vibeshort_users/{uid}` profile doc.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _nameCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _referralCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _isSignup = false;
  bool _busy = false;
  // 18+ gate (signup only): VibeShort includes real-money
  // withdrawals and is for adults only (Privacy Policy §7, Terms
  // §1). A plain self-confirmation — no ID is collected.
  bool _is18Plus = false;
  bool _prefilled = false;

  @override
  void initState() {
    super.initState();
    _prefillEmail();
    // test-apk-75 self-heal: if a persisted session finishes
    // restoring AFTER the splash gate already routed here (the
    // recurring "login again" bounce — the native restore lost
    // its race against the gate on a slow device), AuthService
    // flips to signed-in when the late event lands; follow it
    // home instead of stranding a signed-in user on this form.
    // An explicit sign-out can never trigger this: it removes
    // the native session, so no late non-null event exists.
    AuthService.instance.addListener(_healIfSignedIn);
  }

  void _healIfSignedIn() {
    if (!mounted || _busy) return;
    if (AuthService.instance.isSignedIn) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    }
  }

  Future<void> _prefillEmail() async {
    if (_prefilled) return;
    _prefilled = true;
    final last = await AuthService.instance.lastEmail();
    if (last != null && mounted && _emailCtrl.text.isEmpty) {
      _emailCtrl.text = last;
    }
  }

  @override
  void dispose() {
    AuthService.instance.removeListener(_healIfSignedIn);
    _nameCtrl.dispose();
    _usernameCtrl.dispose();
    _referralCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  String _cleanUsername(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9._]'), '');

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;
    if (email.isEmpty || !email.contains('@')) {
      _toast('Please enter a valid email address.');
      return;
    }
    if (pass.length < 6) {
      _toast('Password must be at least 6 characters.');
      return;
    }
    setState(() => _busy = true);
    final auth = context.read<AuthService>();
    try {
      if (_isSignup) {
        final name = _nameCtrl.text.trim();
        final username = _cleanUsername(_usernameCtrl.text);
        if (name.isEmpty) {
          _toast('Please enter your name.');
          return;
        }
        if (username.length < 3) {
          _toast('Username must be at least 3 characters (a-z, 0-9, . _)');
          return;
        }
        if (!_is18Plus) {
          _toast(
              'VibeShort is for people aged 18 and over. Please confirm your age to continue.');
          return;
        }
        // The uniqueness check is best-effort: if the CHECK
        // itself throws (Firestore unreachable — e.g. a Fire
        // tablet without Google Play Services, the Amazon
        // review environment), signup proceeds anyway instead
        // of dying before the account is even created.
        var taken = false;
        try {
          taken = await FirestoreService.instance.usernameTaken(username);
        } catch (_) {
          taken = false;
        }
        if (taken) {
          _toast('This username is taken. Please pick another one.');
          return;
        }
        final uid = await auth.signUp(email, pass);
        // From here on the account EXISTS — nothing below may
        // surface as a signup failure (the Amazon rejection:
        // a post-create step erroring made "Create Account"
        // look broken even though the account was created).
        // The display name is cosmetic; its failure is ignored.
        try {
          await auth.updateDisplayName(name);
        } catch (_) {}
        // The profile doc gets ONE retry; if it still fails,
        // the chosen identity is stashed locally and the
        // MainShell self-heal creates the doc on a later
        // launch — signup itself proceeds into the app now.
        // EXCEPT the username race: if someone else claimed this
        // name between the pre-check and the profile write, the
        // transaction throws 'This username is taken' — retrying
        // or stashing would leave a broken account, so the
        // just-created empty auth account is deleted and the user
        // stays on this screen to pick another username.
        var profileCreated = false;
        var usernameTakenAfterSignup = false;
        for (var attempt = 0; attempt < 2 && !profileCreated; attempt++) {
          try {
            await FirestoreService.instance.createUserProfile(
              uid: uid,
              displayName: name,
              username: username,
              email: email,
            );
            profileCreated = true;
          } catch (e) {
            if (e.toString().contains('This username is taken')) {
              usernameTakenAfterSignup = true;
              break;
            }
          }
        }
        if (usernameTakenAfterSignup) {
          try {
            await auth.deleteCurrentUser();
          } catch (_) {}
          _toast(
              'This username was just taken by someone else. Please pick another one.');
          return;
        }
        if (!profileCreated) {
          await PrefsService.savePendingProfile(
            displayName: name,
            username: username,
            email: email,
          );
        }
        // Optional referral code: records who invited this
        // user. The code works with or without its "VIBE-"
        // prefix; an unknown code no longer fails silently —
        // the user is told (user's order, Nov 24) — but it
        // never blocks the signup itself.
        final refCode = _referralCtrl.text.trim();
        var refNotFound = false;
        if (refCode.isNotEmpty) {
          refNotFound = !await FirestoreService.instance.recordReferral(
            newUid: uid,
            rawCode: refCode,
          );
        }
        if (refNotFound) {
          _toast(
              'Referral code not found — your account was created without it.');
        }
      } else {
        await auth.signIn(email, pass);
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final email = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Reset password'),
        content: TextField(
          controller: emailCtrl,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(hintText: 'Your email address'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(emailCtrl.text.trim()),
            child: const Text('Send reset link'),
          ),
        ],
      ),
    );
    if (email == null || email.isEmpty) return;
    try {
      await context.read<AuthService>().sendPasswordReset(email);
      _toast('Password reset email sent. Please check your inbox.');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 24),
              Center(
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    // Logo 1 "Play-V" lives on its brand-dark tile
                    // in both themes (same treatment as the
                    // launcher icon, build 16).
                    color: AppTheme.bgDark,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppTheme.hairline),
                  ),
                  child: Center(
                    child: Image.asset(
                      'assets/images/logo_mark.png',
                      width: 54,
                      height: 50,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Center(
                child: Text(
                  'VibeShort',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.text,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                  'Watch, create, feel the vibe',
                  style: TextStyle(color: AppTheme.muted, fontSize: 14),
                ),
              ),
              const SizedBox(height: 32),
              // Login / Sign up toggle
              Container(
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    _tab('Log in', !_isSignup,
                        () => setState(() => _isSignup = false)),
                    _tab('Sign up', _isSignup,
                        () => setState(() => _isSignup = true)),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (_isSignup) ...[
                TextField(
                  controller: _nameCtrl,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    hintText: 'Your name',
                    prefixIcon: Icon(Icons.person_outline),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _usernameCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Username (unique)',
                    prefixIcon: Icon(Icons.alternate_email),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _referralCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    hintText: 'Referral code (optional)',
                    prefixIcon: Icon(Icons.group_add_outlined),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  hintText: 'Email address',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  hintText: 'Password',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              if (_isSignup) ...[
                const SizedBox(height: 4),
                // 18+ gate: shown before the Create button so the
                // confirmation is given before the account exists.
                CheckboxListTile(
                  value: _is18Plus,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _is18Plus = v ?? false),
                  title: const Text(
                    'I confirm I am 18 years or older',
                    style: TextStyle(fontSize: 14),
                  ),
                  subtitle: const Text(
                    'VibeShort includes real-money withdrawals and is for adults only.',
                    style: TextStyle(fontSize: 12),
                  ),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
              if (!_isSignup)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : _forgotPassword,
                    child: const Text('Forgot password?'),
                  ),
                ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Text(_isSignup ? 'Create account' : 'Log in'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(String label, bool selected, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            gradient: selected ? AppTheme.primaryGradient : null,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : AppTheme.muted,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
