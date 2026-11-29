/// SAFENAV CAVITE - Emergency Screen
///
/// Main emergency screen per Figma "Emergency (1)" reference:
/// - Dark theme throughout
/// - Red SOS warning banner at top
/// - Large centered SOS button with 3-second hold activation
/// - "Hold for 3 seconds to activate" instruction below button
/// - "Call for help" section with 4 service buttons:
///   Fire Station, Hospital, Police Station, Campus Security
/// - Bottom action sheet: "Send Alert" (red) + "Enter evacuation route" (blue)
///
/// Layout tokens (colors/sizes) were sampled from the Figma frame; see
/// [_EmergencyTokens]. Text sizes, paddings and radii were re-measured against
/// the exported frame (2x). The "Call for help" captions show the role and
/// phone number of the matching Firestore contact. Preserves all SOS activation logic, location retrieval, and emergency
/// report creation from the previous implementation. Only the presentation
/// layer is replaced to match the approved Figma design.
///
/// Removed (not in Figma):
/// - Emergency Contacts list section (Firestore contacts)
/// - Nearest Safety Locations section (assembly point + evacuation route cards)
/// - Safety Information dialog
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart' hide NavigationDestination;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../shared/widgets/widgets.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/emergency_report.dart';
import '../../data/models/campus_service_contact.dart';
import '../providers/emergency_providers.dart';
import '../../../navigation/data/models/navigation_models.dart';
import '../../../navigation/presentation/providers/navigation_providers.dart';

/// Emergency screen - 3rd tab in bottom navigation
///
/// Forces dark theme per Figma Emergency (1). Routes to [EmergencyStatusScreen]
/// when an active emergency report exists.
class EmergencyScreen extends ConsumerWidget {
  const EmergencyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Force dark theme for the emergency screen per Figma Emergency (1)
    return Theme(
      data: AppTheme.darkTheme,
      child: const _EmergencyScreenContent(),
    );
  }
}

/// Delegates between the main emergency screen and the full-screen status screen.
class _EmergencyScreenContent extends ConsumerWidget {
  const _EmergencyScreenContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeReportAsync = ref.watch(activeEmergencyReportProvider);
    final sosState = ref.watch(sosActivationStateProvider);

    return activeReportAsync.when(
      data: (activeReport) {
        final hasActiveReport = activeReport != null && activeReport.isActive;
        final hasReportCreated = sosState.isReportCreated && sosState.report != null;

        if (hasActiveReport) {
          return EmergencyStatusScreen(report: activeReport);
        }
        if (hasReportCreated) {
          return EmergencyStatusScreen(report: sosState.report!);
        }
        return const EmergencyMainScreen();
      },
      loading: () => const EmergencyMainScreen(),
      error: (_, __) => const EmergencyMainScreen(),
    );
  }
}

/// Design tokens sampled from the Figma "Emergency (1)" frame.
class _EmergencyTokens {
  const _EmergencyTokens._();

  static const Color background = Color(0xFF181818);
  static const Color sosRed = Color(0xFFF60004);
  static const Color evacBlue = Color(0xFF0720C0);
  static const Color fire = Color(0xFF8F0002);
  static const Color hospital = Color(0xFF0B3A38);
  static const Color police = Color(0xFF0E27CE);
  static const Color campus = Color(0xFF522E6B);
  static const Color sheet = Colors.white;
  static const Color sheetHandle = Color(0xFF5D5D5D);

  static const Color callBorder = Color(0xFFDBDBDB);
  static const Color callSubtitle = Color(0xFFD9D9D9);

  static const double sosDiameter = 150;
  static const double sheetButtonHeight = 55;
  static const double sheetButtonMaxWidth = 269;
  static const double callButtonHeight = 42.5;
}

/// Main emergency screen content
class EmergencyMainScreen extends ConsumerStatefulWidget {
  const EmergencyMainScreen({super.key});

  @override
  ConsumerState<EmergencyMainScreen> createState() => _EmergencyMainScreenState();
}

class _EmergencyMainScreenState extends ConsumerState<EmergencyMainScreen>
    with SingleTickerProviderStateMixin {
  Timer? _holdTimer;
  late final AnimationController _holdProgressController;
  bool _evacuationRouteNavigating = false;

  @override
  void initState() {
    super.initState();
    _holdProgressController = AnimationController(
      duration: const Duration(seconds: 3),
      vsync: this,
    );
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _holdProgressController.dispose();
    super.dispose();
  }

  // -----------------------------------------------------------------------
  // SOS activation logic (unchanged behaviour)
  // -----------------------------------------------------------------------

  void _startSosHold() {
    final current = ref.read(sosActivationStateProvider);
    if (!(current.isIdle || current.isError)) return;

    _holdTimer?.cancel();
    final notifier = ref.read(sosActivationStateProvider.notifier);
    notifier.state = const SosActivationState.confirming(holdProgress: 0);

    _holdProgressController.forward(from: 0);
    _holdTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final progress = (_holdProgressController.value * 100).round();
      notifier.state = SosActivationState.confirming(holdProgress: progress);

      if (progress >= 100) {
        timer.cancel();
        _triggerSosConfirmation();
      }
    });
  }

  void _cancelSosHold() {
    // Ignore the tap-cancel that fires once the confirmation dialog opens.
    if (_holdTimer == null) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdProgressController.stop();
    _holdProgressController.reset();
    ref.read(sosActivationStateProvider.notifier).state = const SosActivationState.idle();
  }

  void _triggerSosConfirmation() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdProgressController.stop();
    _holdProgressController.reset();
    _showConfirmationDialog();
  }

  void _showConfirmationDialog() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _SosConfirmationDialog(
        onCancel: () {
          Navigator.pop(dialogContext);
          ref.read(sosActivationStateProvider.notifier).state = const SosActivationState.idle();
        },
        onConfirm: () {
          Navigator.pop(dialogContext);
          _activateSos();
        },
      ),
    );
  }

  Future<void> _activateSos() async {
    final notifier = ref.read(sosActivationStateProvider.notifier);
    notifier.state = const SosActivationState.gettingLocation();

    try {
      // Get current location
      final locationResult = await ref.read(currentEmergencyLocationProvider.future);
      if (locationResult == null) {
        notifier.state = const SosActivationState.error(
          message: 'Unable to get your location. Please enable GPS and try again.',
        );
        return;
      }

      notifier.state = const SosActivationState.creatingReport();

      // Get current user info
      final userId = ref.read(currentUserIdProvider);
      final userName = ref.read(currentUserNameProvider);
      final userPhone = ref.read(currentUserPhoneProvider);

      if (userId == null) {
        notifier.state = const SosActivationState.error(
          message: 'User not authenticated. Please log in and try again.',
        );
        return;
      }

      // Create emergency report via repository
      final repository = ref.read(emergencyRepositoryProvider);
      final report = EmergencyReport.create(
        id: 'emergency_${DateTime.now().millisecondsSinceEpoch}',
        userId: userId,
        userName: userName ?? 'Unknown User',
        userPhone: userPhone ?? '',
        userLocation: locationResult,
        type: EmergencyType.other(),
        description: 'SOS activated from emergency screen',
      );

      final result = await repository.createReport(report);

      result.fold(
        (failure) {
          notifier.state = SosActivationState.error(message: failure.message);
        },
        (createdReport) {
          notifier.state = SosActivationState.reportCreated(report: createdReport);
          // The activeEmergencyReportProvider stream will pick this up and show status screen
        },
      );
    } catch (e) {
      notifier.state = SosActivationState.error(message: 'Error: $e');
    }
  }

  // -----------------------------------------------------------------------
  // Build
  // -----------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final sosState = ref.watch(sosActivationStateProvider);
    final contactsAsync = ref.watch(campusServiceContactsStreamProvider);

    return Scaffold(
      backgroundColor: _EmergencyTokens.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(context),
            // Scrollable middle area: never overflows on short screens, and
            // spreads the banner / SOS / call sections on tall ones.
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildSosBanner(),
                          const SizedBox(height: 16),
                          const Spacer(),
                          _buildSosButtonSection(sosState),
                          const SizedBox(height: 16),
                          const Spacer(),
                          _buildCallForHelp(contactsAsync),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _buildBottomSheet(context),
          ],
        ),
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Header: "Emergency" title + info icon
  // -----------------------------------------------------------------------

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'Emergency',
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
          ),
          IconButton(
            onPressed: () => _showSafetyInfoDialog(context),
            tooltip: 'Safety Information',
            icon: const Icon(Icons.info_outline, color: Colors.white, size: 22),
          ),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // SOS Warning Banner (red, white 1px border, centered text)
  // -----------------------------------------------------------------------

  Widget _buildSosBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      // 29dp side padding reproduces the Figma line breaks:
      // "...to immediately / call the campus security and emergency /
      // services with your location."
      padding: const EdgeInsets.fromLTRB(29, 10, 29, 9),
      decoration: BoxDecoration(
        color: _EmergencyTokens.sosRed,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: const [
          // Figma places the title row ~9dp left of the banner centre.
          Padding(
            padding: EdgeInsets.only(right: 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.warning_amber_outlined, color: Colors.black, size: 16),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Emergency SOS',
                    style: TextStyle(
                      color: Colors.black,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: 3),
          Text(
            'Hold the button for 3 seconds to immediately call the campus security and emergency services with your location.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.black,
              fontSize: 14,
              fontWeight: FontWeight.w300,
              height: 1.23,
            ),
          ),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // SOS Button + hold instruction
  // -----------------------------------------------------------------------

  Widget _buildSosButtonSection(SosActivationState sosState) {
    final holdProgress = sosState.holdProgress;
    final showProgress = sosState.isConfirming && holdProgress > 0 && holdProgress < 100;
    final busy = !(sosState.isIdle || sosState.isError || sosState.isConfirming);
    const diameter = _EmergencyTokens.sosDiameter;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: diameter + 24,
          height: diameter + 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Hold progress ring (only while holding)
              if (showProgress)
                SizedBox(
                  width: diameter + 16,
                  height: diameter + 16,
                  child: CircularProgressIndicator(
                    value: holdProgress / 100,
                    strokeWidth: 5,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    strokeCap: StrokeCap.round,
                  ),
                ),

              // SOS button: 3-second press-and-hold. Assistive tech users get a
              // direct activate action that opens the confirmation dialog.
              Semantics(
                button: true,
                label: 'Emergency SOS. Hold for 3 seconds to activate.',
                onTap: busy ? null : _showConfirmationDialog,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (_) => _startSosHold(),
                  onTapUp: (_) => _cancelSosHold(),
                  onTapCancel: _cancelSosHold,
                  child: AnimatedScale(
                    scale: showProgress ? 0.96 : 1.0,
                    duration: const Duration(milliseconds: 150),
                    child: Opacity(
                      opacity: busy ? 0.6 : 1.0,
                      child: Container(
                        width: diameter,
                        height: diameter,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _EmergencyTokens.sosRed,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1),
                        ),
                        child: const Text(
                          'SOS',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: showProgress
              ? Text(
                  'Hold for ${(3 - holdProgress / 100 * 3).toStringAsFixed(1)}s...',
                  key: const ValueKey('progress'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                )
              : const Text(
                  'Hold for 3 seconds to activate',
                  key: ValueKey('instruction'),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
      ],
    );
  }

  // -----------------------------------------------------------------------
  // "Call for help" section (title + subtitle + 2x2 service buttons)
  // -----------------------------------------------------------------------

  Widget _buildCallForHelp(AsyncValue<List<CampusServiceContact>> contactsAsync) {
    // Figma: content starts 24dp from the left and ends 16dp from the right.
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Call for help',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 1),
          const Text(
            'Your location is sent in every call',
            style: TextStyle(
              color: _EmergencyTokens.callSubtitle,
              fontSize: 10,
              fontWeight: FontWeight.w500,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 11),
          contactsAsync.when(
            data: _buildCallGrid,
            // Keep the grid's layout while loading; buttons stay disabled
            // until a matching active contact is available.
            loading: () => _buildCallGrid(const []),
            error: (error, _) => _buildErrorContacts(
              context,
              error.toString(),
              onRetry: () => ref.invalidate(campusServiceContactsStreamProvider),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCallGrid(List<CampusServiceContact> contacts) {
    // Match buttons by the `type` field stored in Firestore:
    // fire → Fire Station, hospital → Hospital, police → Police Station,
    // security → Campus Security.
    final fireStation = _findByType(contacts, 'fire');
    final hospital = _findByType(contacts, 'hospital');
    final policeStation = _findByType(contacts, 'police');
    final campusSecurity = _findByType(contacts, 'security');

    const columnGap = SizedBox(width: 15);

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _callButton(
                'Fire Station',
                'Fireman',
                Icons.local_fire_department_outlined,
                _EmergencyTokens.fire,
                fireStation,
              ),
            ),
            columnGap,
            Expanded(
              child: _callButton(
                'Hospital',
                'Nurse',
                Icons.medical_services_outlined,
                _EmergencyTokens.hospital,
                hospital,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _callButton(
                'Police Station',
                'Police',
                Icons.local_police_outlined,
                _EmergencyTokens.police,
                policeStation,
              ),
            ),
            columnGap,
            Expanded(
              child: _callButton(
                'Campus Security',
                'Security',
                Icons.security,
                _EmergencyTokens.campus,
                campusSecurity,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Returns the first contact whose `type` matches [type], or `null` if none
  /// is found. Avoids `firstWhereOrNull` which isn't available in this SDK.
  CampusServiceContact? _findByType(List<CampusServiceContact> contacts, String type) {
    for (final contact in contacts) {
      if (contact.type == type) return contact;
    }
    return null;
  }

  /// [defaultRole] is shown until a matching `emergency_contacts` document is
  /// available; once it is, the contact's own role and phone number are used.
  Widget _callButton(
    String label,
    String defaultRole,
    IconData icon,
    Color color,
    CampusServiceContact? contact,
  ) {
    final available = contact != null && contact.isActive;
    final role = contact != null && contact.role.trim().isNotEmpty
        ? contact.role.trim()
        : defaultRole;
    final phone = contact?.phoneNumber.trim() ?? '';

    return _EmergencyCallButton(
      label: label,
      role: role,
      phone: phone,
      icon: icon,
      color: color,
      isAvailable: available,
      onCall: available ? () => _makePhoneCall(contact.phoneNumber) : null,
    );
  }

  // -----------------------------------------------------------------------
  // Bottom sheet: handle + Send Alert (red) + Enter evacuation route (blue)
  // -----------------------------------------------------------------------

  Widget _buildBottomSheet(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: _EmergencyTokens.sheet,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(24, 7, 24, 24 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22,
            height: 3,
            decoration: BoxDecoration(
              color: _EmergencyTokens.sheetHandle,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 25),
          // Figma centres the action buttons ~4dp right of the screen centre.
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _EmergencyTokens.sheetButtonMaxWidth,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SheetActionButton(
                    label: 'Send Alert',
                    color: _EmergencyTokens.sosRed,
                    semanticLabel: 'Send emergency alert',
                    onPressed: _showConfirmationDialog,
                  ),
                  const SizedBox(height: 11),
                  _SheetActionButton(
                    label: 'Enter evacuation route',
                    color: _EmergencyTokens.evacBlue,
                    semanticLabel: 'Enter evacuation route',
                    onPressed: _evacuationRouteNavigating
                        ? null
                        : () {
                            setState(() => _evacuationRouteNavigating = true);
                            Navigator.pushNamed(context, '/emergency/evacuation').then((_) {
                              if (mounted) {
                                setState(() => _evacuationRouteNavigating = false);
                              }
                            });
                          },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Emergency Contacts (error state only - list removed per Figma)
  // -----------------------------------------------------------------------

  Widget _buildErrorContacts(
    BuildContext context,
    String error, {
    VoidCallback? onRetry,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: InlineError(
        title: 'Failed to load emergency contacts',
        message: error,
        icon: Icons.error_outline,
        onRetry: onRetry,
        retryLabel: 'Retry',
        iconColor: colorScheme.error,
      ),
    );
  }

  // -----------------------------------------------------------------------
  // Safety Information Dialog (kept - info icon in header)
  // -----------------------------------------------------------------------

  void _showSafetyInfoDialog(BuildContext context) {
    final safetyItems = [
      const SafetyInfo(
        icon: Icons.check_circle_outline,
        title: 'Know Your Exits',
        description: 'Familiarize yourself with building exits and evacuation routes.',
      ),
      const SafetyInfo(
        icon: Icons.check_circle_outline,
        title: 'Stay Calm',
        description: 'In an emergency, remain calm and follow instructions from authorities.',
      ),
      const SafetyInfo(
        icon: Icons.check_circle_outline,
        title: 'Buddy System',
        description: 'Always inform someone of your location when moving around campus.',
      ),
      const SafetyInfo(
        icon: Icons.check_circle_outline,
        title: 'Emergency Kit',
        description: 'Keep a small emergency kit with water, flashlight, and whistle.',
      ),
    ];

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.shield, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            const Text('Safety Information'),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: safetyItems
                .map((item) => Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(item.icon, color: Theme.of(context).colorScheme.primary, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.description,
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ))
                .toList(),
          ),
        ),
        actions: [
          AppTextButton(
            onPressed: () => Navigator.pop(context),
            label: 'Close',
          ),
        ],
      ),
    );
  }

  Future<void> _makePhoneCall(String phoneNumber) async {
    final uri = Uri.parse('tel:$phoneNumber');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not launch phone dialer for $phoneNumber'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }
}

/// SOS Confirmation Dialog (dark theme per Figma)
///
/// Uses a custom [Dialog] with a [Column] layout instead of [AlertDialog]
/// to prevent overflow on small screens, keep the Cancel button centered
/// horizontally at the bottom, and remain responsive across form factors.
class _SosConfirmationDialog extends StatelessWidget {
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  const _SosConfirmationDialog({
    required this.onCancel,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      backgroundColor: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.85,
          maxHeight: MediaQuery.of(context).size.height * 0.60,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header: icon + title
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: colorScheme.error, size: 28),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Activate Emergency SOS?',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Description
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: Text(
                'This will immediately alert campus security and emergency services with your current location. Your emergency contacts will also be notified.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ),

            const Divider(height: 1),

            // Action buttons at the bottom - Cancel centered horizontally
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: AppTextButton(
                      onPressed: onCancel,
                      label: 'Cancel',
                      fullWidth: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: AppFilledButton(
                      onPressed: onConfirm,
                      label: 'Activate SOS',
                      backgroundColor: colorScheme.error,
                      foregroundColor: colorScheme.onError,
                      fullWidth: true,
                      semanticLabel: 'Activate emergency SOS',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-width pill action used in the bottom sheet (Figma: Send Alert /
/// Enter evacuation route). 55dp tall, 8dp radius, 20sp bold white label.
class _SheetActionButton extends StatelessWidget {
  final String label;
  final Color color;
  final String semanticLabel;
  final VoidCallback? onPressed;

  const _SheetActionButton({
    required this.label,
    required this.color,
    required this.semanticLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: Opacity(
        opacity: onPressed == null ? 0.6 : 1.0,
        child: Material(
          color: color,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: double.infinity,
              height: _EmergencyTokens.sheetButtonHeight,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Emergency call button for direct service calls (Figma "Call for help").
///
/// Solid colour fill, 1dp light-grey border, 8dp radius: leading outlined
/// service icon, semibold label, a "role • phone" caption (role and phone come
/// from the Firestore contact) and a trailing phone icon.
class _EmergencyCallButton extends StatelessWidget {
  final String label;
  final String role;
  final String phone;
  final IconData icon;
  final Color color;
  final bool isAvailable;
  final VoidCallback? onCall;

  const _EmergencyCallButton({
    required this.label,
    required this.role,
    required this.phone,
    required this.icon,
    required this.color,
    required this.isAvailable,
    this.onCall,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: isAvailable,
      label: phone.isEmpty ? 'Call $label' : 'Call $label, $phone',
      excludeSemantics: true,
      onTap: isAvailable ? onCall : null,
      child: Opacity(
        opacity: isAvailable ? 1.0 : 0.5,
        child: Material(
          color: color,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(
              color: _EmergencyTokens.callBorder,
              width: 1,
            ),
          ),
          child: InkWell(
            onTap: isAvailable ? onCall : null,
            child: SizedBox(
              height: _EmergencyTokens.callButtonHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 0, 10, 0),
                child: Row(
                  children: [
                    Icon(icon, color: Colors.white, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                height: 1.15,
                              ),
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: _buildCaption(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.phone_outlined, color: Colors.white, size: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Fireman • (046) 422 9110": regular role, small dot, bold phone number.
  Widget _buildCaption() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          role,
          maxLines: 1,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 8.5,
            fontWeight: FontWeight.w400,
            height: 1.2,
          ),
        ),
        if (phone.isNotEmpty) ...[
          const SizedBox(width: 7),
          const SizedBox(
            width: 2,
            height: 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            phone,
            maxLines: 1,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 7.5,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ],
    );
  }
}


/// Safety info data class
class SafetyInfo {
  final IconData icon;
  final String title;
  final String description;

  const SafetyInfo({
    required this.icon,
    required this.title,
    required this.description,
  });
}

/// Full-screen emergency status screen
class EmergencyStatusScreen extends ConsumerWidget {
  final EmergencyReport report;

  const EmergencyStatusScreen({super.key, required this.report});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watch the report for real-time updates from Firestore stream
    final reportAsync = ref.watch(activeEmergencyReportProvider);

    return reportAsync.when(
      data: (updatedReport) {
        final currentReport = updatedReport ?? report;
        if (!currentReport.isActive) {
          // If report is no longer active, pop back to main screen
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) {
              Navigator.pop(context);
            }
          });
        }
        return EmergencyStatusView(report: currentReport);
      },
      loading: () => EmergencyStatusView(report: report),
      error: (_, __) => EmergencyStatusView(report: report),
    );
  }
}

class EmergencyStatusView extends ConsumerWidget {
  final EmergencyReport report;

  const EmergencyStatusView({super.key, required this.report});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final canCancel = report.canCancel;

    // Watch assembly point and evacuation route for this location
    final assemblyPointAsync = ref.watch(nearestAssemblyPointProvider);
    final evacuationRouteAsync = ref.watch(nearestEvacuationRouteProvider);

    return PopScope(
      canPop: false, // Prevent accidental back navigation
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canCancel) {
          _showCancelDialog(context, ref);
        }
      },
      child: Theme(
        data: AppTheme.darkTheme,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Emergency Status'),
            centerTitle: true,
            elevation: 0,
            automaticallyImplyLeading: false,
            actions: [
              if (canCancel)
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => _showCancelDialog(context, ref),
                  tooltip: 'Cancel Emergency',
                ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  // Status header
                  _buildStatusHeader(context, colorScheme),

                  const SizedBox(height: 24),

                  // Location info
                  _buildLocationInfo(context),

                  const SizedBox(height: 24),

                  // Assembly Point & Evacuation Route (if available)
                  _buildSafetyLocations(context, ref, assemblyPointAsync, evacuationRouteAsync),

                  const SizedBox(height: 24),

                  // Responder info (if assigned)
                  if (report.responder != null) _buildResponderInfo(context, report.responder!),

                  const SizedBox(height: 24),

                  // Timeline / Notes
                  Expanded(child: _buildTimeline(context, report)),

                  const SizedBox(height: 16),

                  // Cancel button (if allowed)
                  if (canCancel) _buildCancelButton(context, ref),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusHeader(BuildContext context, ColorScheme colorScheme) {
    final status = report.status;
    final statusColor = status.when(
      pending: () => Colors.orange,
      connecting: () => Colors.orange,
      acknowledged: () => Colors.blue,
      dispatched: () => Colors.purple,
      arrived: () => Colors.green,
      resolved: () => Colors.green,
      cancelled: () => Colors.grey,
      failed: () => colorScheme.error,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: statusColor.withValues(alpha: 0.5), width: 1),
      ),
      child: Column(
        children: [
          // Status icon
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: statusColor,
              shape: BoxShape.circle,
            ),
            child: Icon(
              _getStatusIcon(status),
              color: Colors.white,
              size: 32,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            status.displayName,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: statusColor,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            report.type.displayName,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          // Progress indicator
          _buildStatusProgress(context, status),
        ],
      ),
    );
  }

  Widget _buildStatusProgress(BuildContext context, EmergencyStatus status) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = _getStatusProgress(status);
    final labels = ['Alerting', 'Acknowledged', 'Dispatched', 'Arrived', 'Resolved'];

    return Column(
      children: [
        LinearProgressIndicator(
          value: progress,
          backgroundColor: colorScheme.surfaceContainerHighest,
          minHeight: 6,
          borderRadius: BorderRadius.circular(3),
          color: status.when(
            pending: () => Colors.orange,
            connecting: () => Colors.orange,
            acknowledged: () => Colors.blue,
            dispatched: () => Colors.purple,
            arrived: () => Colors.green,
            resolved: () => Colors.green,
            cancelled: () => Colors.grey,
            failed: () => colorScheme.error,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: labels.asMap().entries.map((entry) {
            final index = entry.key;
            final label = entry.value;
            final isActive = index <= _getStatusIndex(status);
            return Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
                color: isActive ? colorScheme.onSurface : colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  IconData _getStatusIcon(EmergencyStatus status) {
    return status.when(
      pending: () => Icons.radar,
      connecting: () => Icons.wifi_tethering,
      acknowledged: () => Icons.check_circle,
      dispatched: () => Icons.local_shipping,
      arrived: () => Icons.location_on,
      resolved: () => Icons.task_alt,
      cancelled: () => Icons.cancel,
      failed: () => Icons.error,
    );
  }

  double _getStatusProgress(EmergencyStatus status) {
    return status.when(
      pending: () => 0.0,
      connecting: () => 0.15,
      acknowledged: () => 0.35,
      dispatched: () => 0.55,
      arrived: () => 0.8,
      resolved: () => 1.0,
      cancelled: () => 0.0,
      failed: () => 0.0,
    );
  }

  int _getStatusIndex(EmergencyStatus status) {
    return status.when(
      pending: () => 0,
      connecting: () => 0,
      acknowledged: () => 1,
      dispatched: () => 2,
      arrived: () => 3,
      resolved: () => 4,
      cancelled: () => -1,
      failed: () => -1,
    );
  }

  Widget _buildLocationInfo(BuildContext context) {
    final location = report.userLocation;
    final colorScheme = Theme.of(context).colorScheme;

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.location_on, color: colorScheme.primary, size: 20),
              const SizedBox(width: 8),
              Text(
                'Your Shared Location',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (location.address?.isNotEmpty == true) ...[
            Text(
              location.address!,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: _buildLocationDetail(
                  context,
                  'Latitude',
                  location.latitude.toStringAsFixed(6),
                ),
              ),
              Expanded(
                child: _buildLocationDetail(
                  context,
                  'Longitude',
                  location.longitude.toStringAsFixed(6),
                ),
              ),
              if (location.accuracy != null)
                Expanded(
                  child: _buildLocationDetail(
                    context,
                    'Accuracy',
                    '${location.accuracy!.toStringAsFixed(0)}m',
                  ),
                ),
            ],
          ),
          if (location.buildingId != null || location.floorId != null || location.roomId != null) ...[
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            if (location.buildingId != null)
              _buildLocationDetail(context, 'Building', location.buildingId!),
            if (location.floorId != null)
              _buildLocationDetail(context, 'Floor', location.floorId!),
            if (location.roomId != null)
              _buildLocationDetail(context, 'Room', location.roomId!),
          ],
        ],
      ),
    );
  }

  Widget _buildLocationDetail(BuildContext context, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
            fontFamily: 'RobotoMono',
          ),
        ),
      ],
    );
  }

  Widget _buildSafetyLocations(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<AssemblyPoint?> assemblyPointAsync,
    AsyncValue<EvacuationRouteSummary?> evacuationRouteAsync,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: assemblyPointAsync.when(
            data: (point) => _AssemblyPointCard(
              point: point,
              onNavigate: point != null ? () => _navigateToSafety(context, ref, point) : null,
            ),
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineLoading(message: 'Loading assembly point...'),
              ),
            ),
            error: (_, _) => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineError(
                  title: 'Unable to load assembly point',
                  message: 'Please try again later.',
                  icon: Icons.error_outline,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: evacuationRouteAsync.when(
            data: (route) => _EvacuationRouteCard(
              route: route,
              onNavigate: route != null ? () => _navigateToSafetyViaRoute(context, ref, route) : null,
            ),
            loading: () => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineLoading(message: 'Loading evacuation route...'),
              ),
            ),
            error: (_, _) => const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineError(
                  title: 'Unable to load evacuation route',
                  message: 'Please try again later.',
                  icon: Icons.error_outline,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _navigateToSafety(BuildContext context, WidgetRef ref, AssemblyPoint point) {
    final destination = NavigationDestination(
      id: 'assembly_${point.id}',
      name: point.name,
      type: DestinationType.assemblyPoint(),
      coordinates: point.latLng,
      description: 'Nearest Assembly Point',
      isAssemblyPoint: true,
    );

    ref.read(navigationDestinationProvider.notifier).state = destination;
    Navigator.pushNamed(context, '/navigation');
  }

  void _navigateToSafetyViaRoute(BuildContext context, WidgetRef ref, EvacuationRouteSummary route) {
    if (route.pathCoordinates.isNotEmpty) {
      final destination = NavigationDestination(
        id: 'evacuation_${route.id}',
        name: route.name,
        type: DestinationType.assemblyPoint(),
        coordinates: route.pathCoordinates.last,
        description: 'Evacuation Route: ${route.name}',
      );

      ref.read(navigationDestinationProvider.notifier).state = destination;
      Navigator.pushNamed(context, '/navigation');
    }
  }

  Widget _buildResponderInfo(BuildContext context, ResponderInfo responder) {
    final colorScheme = Theme.of(context).colorScheme;

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.person_pin, color: colorScheme.primary, size: 20),
              const SizedBox(width: 8),
              Text(
                'Assigned Responder',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: colorScheme.primaryContainer,
                child: Text(
                  responder.name.isNotEmpty ? responder.name[0].toUpperCase() : '?',
                  style: TextStyle(
                    color: colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      responder.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      responder.role,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (responder.etaMinutes != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'ETA: ${responder.etaMinutes} min',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.primary,
                      ),
                    ),
                    if (responder.vehicleId != null)
                      Text(
                        responder.vehicleId!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
            ],
          ),
          if (responder.phone.isNotEmpty) ...[
            const SizedBox(height: 12),
            AppOutlinedButton(
              onPressed: () => _makePhoneCallStatus(context, responder.phone),
              label: 'Call Responder',
              icon: Icons.call,
              size: ButtonSize.small,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _makePhoneCallStatus(BuildContext context, String phoneNumber) async {
    final uri = Uri.parse('tel:$phoneNumber');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Widget _buildTimeline(BuildContext context, EmergencyReport report) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Timeline',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              children: [
                _buildTimelineItem(
                  context,
                  'Emergency Reported',
                  report.createdAt,
                  Icons.sos,
                  Colors.red,
                  isFirst: true,
                ),
                if (report.acknowledgedAt != null)
                  _buildTimelineItem(
                    context,
                    'Security Acknowledged',
                    report.acknowledgedAt!,
                    Icons.check_circle,
                    Colors.blue,
                  ),
                if (report.dispatchedAt != null)
                  _buildTimelineItem(
                    context,
                    'Help Dispatched',
                    report.dispatchedAt!,
                    Icons.local_shipping,
                    Colors.purple,
                  ),
                if (report.arrivedAt != null)
                  _buildTimelineItem(
                    context,
                    'Responder Arrived',
                    report.arrivedAt!,
                    Icons.location_on,
                    Colors.green,
                  ),
                if (report.resolvedAt != null)
                  _buildTimelineItem(
                    context,
                    'Resolved',
                    report.resolvedAt!,
                    Icons.task_alt,
                    Colors.green,
                    isLast: true,
                  ),
                if (report.cancelledAt != null)
                  _buildTimelineItem(
                    context,
                    'Cancelled',
                    report.cancelledAt!,
                    Icons.cancel,
                    Colors.grey,
                    isLast: true,
                  ),
                // Notes
                ...(report.notes?.map((note) => _buildNoteItem(context, note)) ?? []),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineItem(
    BuildContext context,
    String title,
    DateTime time,
    IconData icon,
    Color color, {
    bool isFirst = false,
    bool isLast = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    color: Colors.grey.withValues(alpha: 0.3),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  _formatTime(time),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoteItem(BuildContext context, String note) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(width: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                note,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
  }

  Widget _buildCancelButton(BuildContext context, WidgetRef ref) {
    return AppOutlinedButton(
      onPressed: () => _showCancelDialog(context, ref),
      label: 'Cancel Emergency',
      icon: Icons.cancel,
      borderColor: Theme.of(context).colorScheme.error,
      foregroundColor: Theme.of(context).colorScheme.error,
    );
  }

  void _showCancelDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surface,
        title: Row(
          children: [
            Icon(Icons.warning, color: Theme.of(context).colorScheme.error),
            const SizedBox(width: 8),
            const Text('Cancel Emergency?'),
          ],
        ),
        content: const Text(
          'Are you sure you want to cancel this emergency alert? This will notify security that you no longer need assistance.',
        ),
        actions: [
          AppTextButton(
            onPressed: () => Navigator.pop(context),
            label: 'Keep Active',
          ),
          AppFilledButton(
            onPressed: () async {
              Navigator.pop(context);
              await ref.read(emergencyRepositoryProvider).cancelReport(report.id, report.userId);
              // The stream will update and navigate back to main screen
            },
            label: 'Cancel Emergency',
            backgroundColor: Theme.of(context).colorScheme.error,
            semanticLabel: 'Cancel this emergency report',
          ),
        ],
      ),
    );
  }
}

/// Assembly point card (used in status screen)
class _AssemblyPointCard extends StatelessWidget {
  final AssemblyPoint? point;
  final VoidCallback? onNavigate;

  const _AssemblyPointCard({
    required this.point,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (point == null) {
      return AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.meeting_room, color: colorScheme.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Text(
                  'Assembly Point',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineLoading(message: 'Loading assembly point...'),
              ),
            ),
          ],
        ),
      );
    }

    final p = point!;

    return AppCard(
      onTap: onNavigate,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.meeting_room, color: Colors.green, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Assembly Point',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (onNavigate != null)
                Icon(Icons.navigate_next, color: colorScheme.primary, size: 28),
            ],
          ),
          const SizedBox(height: 12),
          if (p.capacity != null && p.capacity! > 0) ...[
            Row(
              children: [
                Icon(Icons.people, size: 16, color: colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  'Capacity: ${p.availableCapacity}/${p.capacity}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (p.buildingId != null) ...[
            Row(
              children: [
                Icon(Icons.business, size: 16, color: colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  p.buildingId!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ],
          if (onNavigate != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: AppFilledButton(
                onPressed: onNavigate,
                label: 'Navigate to Safety',
                icon: Icons.directions_walk,
                size: ButtonSize.small,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Evacuation route card (used in status screen)
class _EvacuationRouteCard extends StatelessWidget {
  final EvacuationRouteSummary? route;
  final VoidCallback? onNavigate;

  const _EvacuationRouteCard({
    required this.route,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (route == null) {
      return AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.route, color: colorScheme.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Text(
                  'Evacuation Route',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: InlineLoading(message: 'Loading evacuation route...'),
              ),
            ),
          ],
        ),
      );
    }

    final r = route!;

    return AppCard(
      onTap: onNavigate,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.purple.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.route, color: Colors.purple, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.name,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Evacuation Route',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (onNavigate != null)
                Icon(Icons.navigate_next, color: colorScheme.primary, size: 28),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.straighten, size: 16, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                '${(r.distanceMeters / 1000).toStringAsFixed(1)} km',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(width: 16),
              Icon(Icons.timer, size: 16, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                '${r.estimatedTimeMinutes} min',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
          if (r.isWheelchairAccessible) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.accessible, size: 16, color: Colors.green),
                const SizedBox(width: 4),
                Text(
                  'Wheelchair Accessible',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.green,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
          if (onNavigate != null) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: AppFilledButton(
                onPressed: onNavigate,
                label: 'Follow Route',
                icon: Icons.directions_run,
                size: ButtonSize.small,
              ),
            ),
          ],
        ],
      ),
    );
  }
}