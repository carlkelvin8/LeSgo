import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/printer_service.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../../../../core/utils/snackbar_utils.dart';
import '../../../provider/main/merchantside/printer_settings_provider.dart';
import '../../../../core/utils/dark_aware_colors.dart';
import '../../../../core/utils/app_localization.dart';

class PrinterSettingsScreen extends ConsumerWidget {
  const PrinterSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return Scaffold(
        backgroundColor: context.bg(const Color(0xFFF8F9FA)),
        appBar: AppBar(title: Text(context.tr('Printer Settings'))),
        body: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Bluetooth receipt printers work on Android devices only. '
            'On iPhone, new orders still appear and ring in the app, but receipts '
            'cannot be printed from here yet.',
            style: TextStyle(fontSize: 15, height: 1.5),
          ),
        ),
      );
    }

    final state = ref.watch(printerSettingsProvider);
    final hp = ResponsiveUtils.horizontalPadding(context);

    return Scaffold(
      backgroundColor: context.bg(const Color(0xFFF8F9FA)),
      appBar: AppBar(
        backgroundColor: context.surf(Colors.white),
        elevation: 0,
        iconTheme: IconThemeData(color: context.txt(Colors.black87)),
        title: Text(
          context.tr('Printer Settings'),
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 18),
            fontWeight: FontWeight.w700,
            color: context.txt(Colors.black87),
          ),
        ),
        centerTitle: true,
      ),
      body: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: hp,
          vertical: ResponsiveUtils.spacing(context, 16),
        ),
        children: [
          _buildConnectedSection(context, ref, state),
          SizedBox(height: ResponsiveUtils.spacing(context, 16)),
          _buildAutoPrintSection(context, ref, state),
          SizedBox(height: ResponsiveUtils.spacing(context, 16)),
          _buildScanSection(context, ref, state),
        ],
      ),
    );
  }

  Widget _buildConnectedSection(
    BuildContext context,
    WidgetRef ref,
    PrinterSettingsState state,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.brd(Colors.grey.shade200)),
      ),
      child: Padding(
        padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('Connected Printer'),
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: ResponsiveUtils.fontSize(context, 15),
                fontWeight: FontWeight.w700,
                color: context.txt(Colors.black87),
              ),
            ),
            SizedBox(height: ResponsiveUtils.spacing(context, 12)),
            if (state.hasSavedPrinter) ...[
              Row(
                children: [
                  Icon(
                    state.isLiveConnected ? Icons.print : Icons.print_outlined,
                    color: state.isLiveConnected
                        ? const Color(0xFF5F2D82)
                        : Colors.orange.shade700,
                    size: 32,
                  ),
                  SizedBox(width: ResponsiveUtils.spacing(context, 12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.connectedName ?? 'Printer',
                          style: TextStyle(
                            fontFamily: 'TT Fors',
                            fontSize: ResponsiveUtils.fontSize(context, 14),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          state.connectedAddress!,
                          style: TextStyle(
                            fontFamily: 'TT Fors',
                            fontSize: ResponsiveUtils.fontSize(context, 11),
                            color: context.sub(Colors.grey.shade600),
                          ),
                        ),
                        if (state.isConnecting)
                          Text(
                            context.tr('Reconnecting...'),
                            style: TextStyle(
                              fontFamily: 'TT Fors',
                              fontSize: ResponsiveUtils.fontSize(context, 11),
                              color: context.acc(const Color(0xFF5F2D82)),
                            ),
                          )
                        else if (!state.isLiveConnected)
                          Text(
                            context.tr('Saved — not connected'),
                            style: TextStyle(
                              fontFamily: 'TT Fors',
                              fontSize: ResponsiveUtils.fontSize(context, 11),
                              color: Colors.orange.shade800,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    state.isLiveConnected
                        ? Icons.check_circle
                        : Icons.warning_amber_rounded,
                    color: state.isLiveConnected
                        ? Colors.green.shade600
                        : Colors.orange.shade700,
                    size: 20,
                  ),
                ],
              ),
              SizedBox(height: ResponsiveUtils.spacing(context, 12)),
              if (!state.isLiveConnected && !state.isConnecting)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.bluetooth_connected, size: 18),
                    label: Text(context.tr('Reconnect')),
                    onPressed: () async {
                      final ok = await ref
                          .read(printerSettingsProvider.notifier)
                          .reconnectSavedPrinter();
                      if (context.mounted) {
                        if (ok) {
                          SnackBarUtils.showSuccess(context, 'Printer reconnected');
                        } else {
                          SnackBarUtils.showError(
                            context,
                            ref.read(printerSettingsProvider).lastError ??
                                'Reconnect failed',
                          );
                        }
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF5F2D82),
                      side: const BorderSide(color: Color(0xFF5F2D82)),
                    ),
                  ),
                ),
              if (!state.isLiveConnected && !state.isConnecting)
                SizedBox(height: ResponsiveUtils.spacing(context, 8)),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.print, size: 18),
                      label: Text(context.tr('Test Print')),
                      onPressed: state.isConnecting
                          ? null
                          : () async {
                              final ok = await ref
                                  .read(printerSettingsProvider.notifier)
                                  .testPrint();
                              if (context.mounted) {
                                if (ok) {
                                  SnackBarUtils.showSuccess(
                                    context,
                                    'Test print sent!',
                                  );
                                } else {
                                  SnackBarUtils.showError(
                                    context,
                                    ref.read(printerSettingsProvider).lastError ??
                                        'Print failed',
                                  );
                                }
                              }
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF5F2D82),
                        side: const BorderSide(color: Color(0xFF5F2D82)),
                      ),
                    ),
                  ),
                  SizedBox(width: ResponsiveUtils.spacing(context, 8)),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.link_off, size: 18),
                      label: Text(context.tr('Disconnect')),
                      onPressed: () {
                        ref.read(printerSettingsProvider.notifier).disconnect();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Icon(Icons.print_disabled, color: context.sub(Colors.grey.shade400), size: 32),
                  SizedBox(width: ResponsiveUtils.spacing(context, 12)),
                  Text(
                    context.tr('No printer connected'),
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: ResponsiveUtils.fontSize(context, 14),
                      color: context.sub(Colors.grey.shade600),
                    ),
                  ),
                ],
              ),
            ],
            if (state.lastError != null) ...[
              SizedBox(height: ResponsiveUtils.spacing(context, 8)),
              Text(
                state.lastError!,
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: ResponsiveUtils.fontSize(context, 11),
                  color: Colors.red.shade700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAutoPrintSection(
    BuildContext context,
    WidgetRef ref,
    PrinterSettingsState state,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.brd(Colors.grey.shade200)),
      ),
      child: SwitchListTile(
        contentPadding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
        title: Text(
          context.tr('Auto-print new orders'),
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 14),
            fontWeight: FontWeight.w600,
            color: context.txt(Colors.black87),
          ),
        ),
        subtitle: Text(
          context.tr('Automatically print receipt when a new order arrives'),
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 11),
            color: context.sub(Colors.grey.shade600),
          ),
        ),
        value: state.isAutoPrintEnabled,
        activeThumbColor: const Color(0xFF5F2D82),
        onChanged: state.hasSavedPrinter
            ? (v) {
                ref.read(printerSettingsProvider.notifier).toggleAutoPrint(v);
              }
            : null,
      ),
    );
  }

  Widget _buildScanSection(
    BuildContext context,
    WidgetRef ref,
    PrinterSettingsState state,
  ) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: context.brd(Colors.grey.shade200)),
      ),
      child: Padding(
        padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  context.tr('Available Printers'),
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 15),
                    fontWeight: FontWeight.w700,
                    color: context.txt(Colors.black87),
                  ),
                ),
                TextButton.icon(
                  icon: state.isScanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 18),
                  label: Text(context.tr('Scan')),
                  onPressed: state.isScanning
                      ? null
                      : () {
                          ref.read(printerSettingsProvider.notifier).scanDevices();
                        },
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF5F2D82),
                  ),
                ),
              ],
            ),
            SizedBox(height: ResponsiveUtils.spacing(context, 8)),
            if (state.lastError != null && !state.isScanning) ...[
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 12)),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(state.lastError!),
                      style: TextStyle(
                        fontFamily: 'TT Fors',
                        fontSize: ResponsiveUtils.fontSize(context, 12),
                        color: Colors.orange.shade900,
                      ),
                    ),
                    if (state.needsPermissionSettings)
                      TextButton(
                        onPressed: () => ref
                            .read(printerSettingsProvider.notifier)
                            .openPermissionSettings(),
                        child: Text(context.tr('Open Settings')),
                      ),
                  ],
                ),
              ),
              SizedBox(height: ResponsiveUtils.spacing(context, 8)),
            ],
            if (!state.hasScanned && state.discoveredDevices.isEmpty && !state.isScanning)
              Padding(
                padding: EdgeInsets.symmetric(
                  vertical: ResponsiveUtils.spacing(context, 16),
                ),
                child: Center(
                  child: Text(
                    context.tr('Tap Scan to list the Bluetooth printers paired with this phone.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: ResponsiveUtils.fontSize(context, 12),
                      color: context.sub(Colors.grey.shade500),
                    ),
                  ),
                ),
              )
            else if (state.discoveredDevices.isEmpty && !state.isScanning && state.lastError == null)
              Padding(
                padding: EdgeInsets.symmetric(
                  vertical: ResponsiveUtils.spacing(context, 24),
                ),
                child: Center(
                  child: Text(
                    'No Bluetooth printers found.\nMake sure the printer is paired with your device.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: ResponsiveUtils.fontSize(context, 12),
                      color: context.sub(Colors.grey.shade500),
                    ),
                  ),
                ),
              )
            else
              ...state.discoveredDevices.map(
                (device) => _printerTile(context, ref, device, state),
              ),
          ],
        ),
      ),
    );
  }

  Widget _printerTile(
    BuildContext context,
    WidgetRef ref,
    PrinterDevice device,
    PrinterSettingsState state,
  ) {
    final isConnected =
        device.address == state.connectedAddress && state.isLiveConnected;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        isConnected ? Icons.print : Icons.print_outlined,
        color: isConnected
            ? context.acc(const Color(0xFF5F2D82))
            : context.sub(Colors.grey.shade600),
      ),
      title: Text(
        device.name,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: ResponsiveUtils.fontSize(context, 14),
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        device.address,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: ResponsiveUtils.fontSize(context, 11),
          color: context.sub(Colors.grey.shade600),
        ),
      ),
      trailing: isConnected
          ? const Icon(Icons.check_circle, color: Colors.green, size: 20)
          : ElevatedButton(
              onPressed: state.isConnecting
                  ? null
                  : () async {
                      final ok = await ref
                          .read(printerSettingsProvider.notifier)
                          .connect(device.address, device.name);
                      if (context.mounted) {
                        if (ok) {
                          SnackBarUtils.showSuccess(
                            context,
                            'Connected to ${device.name}',
                          );
                        } else {
                          SnackBarUtils.showError(
                            context,
                            ref.read(printerSettingsProvider).lastError ??
                                'Connection failed',
                          );
                        }
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5F2D82),
                foregroundColor: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: ResponsiveUtils.spacing(context, 12),
                ),
                textStyle: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: ResponsiveUtils.fontSize(context, 11),
                ),
              ),
              child: state.isConnecting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(context.tr('Connect')),
            ),
    );
  }
}
