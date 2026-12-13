import 'package:flutter/material.dart';

/// Avatar that shows the user's initial letter whenever there is no
/// photo URL — or the photo fails to load (broken URL, deleted image,
/// offline).
///
/// F2 fix (Dec 2026): previously a failed load left a blank circle,
/// because `onBackgroundImageError` was an empty no-op and the
/// fallback letter was only shown when the URL was empty. This widget
/// tracks the load error and falls back to the letter (or icon) then.
class UserAvatar extends StatefulWidget {
  const UserAvatar({
    super.key,
    required this.photoUrl,
    this.name = '',
    this.radius,
    this.backgroundColor,
    this.textStyle,
    this.icon,
    this.iconSize,
    this.iconColor,
  });

  /// Photo URL; empty means "no photo" — the fallback shows at once.
  final String photoUrl;

  /// Display name; its first letter is the fallback.
  final String name;

  final double? radius;
  final Color? backgroundColor;

  /// Style for the fallback letter. Defaults to white, bold, sized
  /// to the radius (radius * 0.74, matching the old 46 -> 34 sites).
  final TextStyle? textStyle;

  /// Optional icon fallback instead of a letter (edit-profile screen).
  final IconData? icon;
  final double? iconSize;
  final Color? iconColor;

  @override
  State<UserAvatar> createState() => _UserAvatarState();
}

class _UserAvatarState extends State<UserAvatar> {
  bool _loadFailed = false;

  @override
  void didUpdateWidget(UserAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new URL deserves a fresh load attempt.
    if (oldWidget.photoUrl != widget.photoUrl) {
      _loadFailed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final showPhoto = widget.photoUrl.isNotEmpty && !_loadFailed;
    final radius = widget.radius ?? 20;
    final fallback = widget.icon != null
        ? Icon(widget.icon,
            size: widget.iconSize ?? radius, color: widget.iconColor)
        : Text(
            widget.name.isNotEmpty ? widget.name[0].toUpperCase() : '?',
            style: widget.textStyle ??
                TextStyle(
                  fontSize: radius * 0.74,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
          );
    return CircleAvatar(
      radius: widget.radius,
      backgroundColor: widget.backgroundColor,
      backgroundImage: showPhoto ? NetworkImage(widget.photoUrl) : null,
      onBackgroundImageError: (_, __) {
        if (mounted && !_loadFailed) {
          setState(() => _loadFailed = true);
        }
      },
      child: showPhoto ? null : fallback,
    );
  }
}
