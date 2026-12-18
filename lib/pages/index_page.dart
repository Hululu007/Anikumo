import 'package:flutter/material.dart';
import 'package:anikumo/pages/menu/menu.dart';
import 'package:anikumo/services/deep_links/app_deep_links.dart';
import 'package:anikumo/services/platform/app_shortcuts.dart';
import 'package:anikumo/services/platform/clipboard_link_watch.dart';

class IndexPage extends StatefulWidget {
  const IndexPage({super.key, required this.location});

  final String location;

  @override
  State<IndexPage> createState() => _IndexPageState();
}

class _IndexPageState extends State<IndexPage> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Startup and onboarding both end here; earlier pushes would be cleared.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppDeepLinks().markReady();
      // Batch 276 (#62): honor a cold-launch shortcut.
      AppShortcuts.markReady();
      // Batch 300 (#17): clipboard work-link prompt.
      ClipboardLinkWatch.check();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMenu(location: widget.location);
  }
}
