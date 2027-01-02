import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/utils/activity_navigation.dart';
import '../screens/history/history_screen.dart';
import '../screens/home/home_screen.dart';
import '../screens/library/library_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../services/cloud_sync_service.dart';
import '../services/document_storage_service.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation>
    with WidgetsBindingObserver {
  int selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      CloudSyncService.instance.syncIfStale();
    }
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    setState(() {
      _ensureTabInitialized(index);
      selectedIndex = index;
    });
  }

  void _ensureTabInitialized(int index) {
    if (_tabs[index] != null) return;
    _tabs[index] = switch (index) {
      0 => HomeScreen(onNavigateTab: _selectTab),
      1 => const LibraryScreen(),
      2 => const HistoryScreen(),
      3 => const ProfileScreen(),
      _ => const SizedBox.shrink(),
    };
  }

  // Only Home mounts on frame 1; Library, History, and Profile initialize
  // lazily on first visit and stay alive once created.
  late final List<Widget?> _tabs = <Widget?>[
    HomeScreen(onNavigateTab: _selectTab),
    null,
    null,
    null,
  ];

  Future<void> _openQuickAiLauncher() async {
    final tool = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Quick AI Studio',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Choose an AI study tool for your PDFs',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
                ),
                const SizedBox(height: 16),
                _QuickToolRow(
                  icon: Icons.auto_awesome_rounded,
                  title: 'AI Study Companion',
                  subtitle: 'Structured notes & topic videos',
                  color: AppTheme.violetAccent,
                  bgColor: AppTheme.pastelLavender,
                  onTap: () => Navigator.pop(sheetContext, 'summary'),
                ),
                const SizedBox(height: 8),
                _QuickToolRow(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: 'Chat with PDF',
                  subtitle: 'Ask questions grounded in your notes',
                  color: AppTheme.secondary,
                  bgColor: AppTheme.pastelSky,
                  onTap: () => Navigator.pop(sheetContext, 'chat'),
                ),
                const SizedBox(height: 8),
                _QuickToolRow(
                  icon: Icons.quiz_outlined,
                  title: 'AI Quiz',
                  subtitle: 'Generate practice MCQs',
                  color: AppTheme.warning,
                  bgColor: AppTheme.pastelAmber,
                  onTap: () => Navigator.pop(sheetContext, 'quiz'),
                ),
                const SizedBox(height: 8),
                _QuickToolRow(
                  icon: Icons.style_outlined,
                  title: 'AI Flashcards',
                  subtitle: 'Active recall flip cards',
                  color: AppTheme.success,
                  bgColor: AppTheme.pastelMint,
                  onTap: () => Navigator.pop(sheetContext, 'flashcards'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (tool == null || !mounted) return;
    final docs = await DocumentStorageService.getSavedDocuments();
    if (!mounted) return;

    if (docs.isEmpty) {
      _selectTab(1);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Upload a PDF in Library first to launch AI tools.'),
        ),
      );
      return;
    }

    if (docs.length == 1) {
      await openToolForDocument(context, docs.first, tool);
      return;
    }

    final picked = await showModalBottomSheet<SavedDocument>(
      context: context,
      builder: (pickerContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select a Document',
                  style: TextStyle(
                    color: AppTheme.textMain,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: docs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final doc = docs[index];
                      return ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: AppTheme.border),
                        ),
                        tileColor: AppTheme.surface,
                        leading: const Icon(
                          Icons.picture_as_pdf_rounded,
                          color: AppTheme.danger,
                        ),
                        title: Text(
                          doc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textMain,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(pickerContext, doc),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (picked != null && mounted) {
      await openToolForDocument(context, picked, tool);
    }
  }

  @override
  Widget build(BuildContext context) {
    debugPrint('[HOME] MainNavigation built (selectedIndex=$selectedIndex)');
    _ensureTabInitialized(selectedIndex);
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: IndexedStack(
        index: selectedIndex,
        children: [
          for (final tab in _tabs) tab ?? const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Container(
            height: 68,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppTheme.border),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.textMain.withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                _DockTabButton(
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  label: 'Home',
                  selected: selectedIndex == 0,
                  onTap: () => _selectTab(0),
                ),
                _DockTabButton(
                  icon: Icons.menu_book_outlined,
                  selectedIcon: Icons.menu_book_rounded,
                  label: 'Library',
                  selected: selectedIndex == 1,
                  onTap: () => _selectTab(1),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Semantics(
                    button: true,
                    label: 'Quick AI Studio',
                    child: Material(
                      color: AppTheme.primary,
                      shape: const CircleBorder(),
                      elevation: 3,
                      shadowColor: AppTheme.primary.withValues(alpha: 0.38),
                      child: InkWell(
                        onTap: _openQuickAiLauncher,
                        customBorder: const CircleBorder(),
                        child: const SizedBox(
                          width: 48,
                          height: 48,
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _DockTabButton(
                  icon: Icons.history_rounded,
                  selectedIcon: Icons.history_rounded,
                  label: 'History',
                  selected: selectedIndex == 2,
                  onTap: () => _selectTab(2),
                ),
                _DockTabButton(
                  icon: Icons.person_outline_rounded,
                  selectedIcon: Icons.person_rounded,
                  label: 'Profile',
                  selected: selectedIndex == 3,
                  onTap: () => _selectTab(3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DockTabButton extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DockTabButton({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: SizedBox(
          height: 54,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: selected ? AppTheme.primarySoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Icon(
                  selected ? selectedIcon : icon,
                  size: 21,
                  color: selected ? AppTheme.primary : AppTheme.textMuted,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppTheme.primary : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickToolRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color bgColor;
  final VoidCallback onTap;

  const _QuickToolRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppTheme.textMain,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppTheme.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
