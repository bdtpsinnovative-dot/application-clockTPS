import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';

class AppUpdateService {
  static bool _isCheckingUpdate = false;
  static bool _isDialogVisible = false;
  static String? _dismissedOptionalVersion;

  /// แยกส่วนเลขเวอร์ชัน (เช่น '1.0.1', 'v1.0.1+5', '1.0.1-beta')
  static List<int> _parseVersionSegments(String raw) {
    final normalized = raw
        .trim()
        .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
        .split('+')
        .first
        .split('-')
        .first;
    if (normalized.isEmpty) return const [0];
    return normalized.split('.').map((segment) {
      final match = RegExp(r'\d+').firstMatch(segment);
      return match != null ? int.parse(match.group(0)!) : 0;
    }).toList();
  }

  /// คืนค่า true เมื่อ currentVersion เก่ากว่า latestVersion
  static bool isVersionOutdated(String currentVersion, String latestVersion) {
    final currentParts = _parseVersionSegments(currentVersion);
    final latestParts = _parseVersionSegments(latestVersion);
    final maxLen = max(currentParts.length, latestParts.length);
    for (int i = 0; i < maxLen; i++) {
      final currentVal = i < currentParts.length ? currentParts[i] : 0;
      final latestVal = i < latestParts.length ? latestParts[i] : 0;
      if (currentVal < latestVal) return true;
      if (currentVal > latestVal) return false;
    }
    return false;
  }

  /// ตรวจสอบเวอร์ชันแอปจาก Backend และแสดง Dialog แจ้งเตือนหากมีเวอร์ชันใหม่
  static Future<void> checkUpdate(
    BuildContext context, {
    bool silent = true,
  }) async {
    if (_isCheckingUpdate || _isDialogVisible) return;
    _isCheckingUpdate = true;

    try {
      String currentVersion = '1.0.0';
      if (!kIsWeb) {
        try {
          final packageInfo = await PackageInfo.fromPlatform();
          currentVersion = packageInfo.version.trim();
        } catch (_) {}
      }

      Map<String, dynamic>? data;
      try {
        final checkUrl = Uri.parse('${AppConfig.apiBaseUrl}/api/check-update');
        final res = await http.get(checkUrl).timeout(
              const Duration(seconds: 4),
            );
        if (res.statusCode == 200) {
          data = jsonDecode(res.body) as Map<String, dynamic>;
        }
      } catch (netErr) {
        debugPrint('[AppUpdateService] Network check failed: $netErr');
      }

      // ถ้าอยู่บน Web หรือเรียก backend ไม่สำเร็จ ให้ใช้ข้อมูล fallback สำหรับพรีวิว UI
      if (data == null) {
        if (!kIsWeb) {
          if (!silent && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('ไม่สามารถตรวจสอบเวอร์ชันล่าสุดได้')),
            );
          }
          return;
        }

        // Demo fallback บน Web เพื่อให้นายเห็นหน้าตา UI ได้ทันที
        data = {
          'latest_version_android': '1.0.1',
          'download_url_android':
              'https://pub-2a877f7cc07b481ca09dec82cb240465.r2.dev/releases/hr-app.apk',
          'force_update_android': true,
          'latest_version_ios': '1.0.1',
          'download_url_ios': 'https://testflight.apple.com/join/BXMvdwVM',
          'force_update_ios': false,
          'change_log':
              '• อัปเดตระบบแชท Omnichannel\n• เพิ่มระบบแจ้งเตือนข้อความใหม่เข้ามือถือแบบแยกสิทธิ์\n• ปรับปรุงความเร็วและความเสถียรทั่วไป',
          'release_date': '2026-11-30',
        };
      }

      final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

      final latestVersion = isIos
          ? (data['latest_version_ios']?.toString() ?? currentVersion)
          : (data['latest_version_android']?.toString() ?? currentVersion);

      final downloadUrl = isIos
          ? (data['download_url_ios']?.toString() ?? '')
          : (data['download_url_android']?.toString() ?? '');

      final forceUpdate = isIos
          ? (data['force_update_ios'] == true)
          : (data['force_update_android'] == true);

      final changeLog = data['change_log']?.toString() ?? '';
      final releaseDate = data['release_date']?.toString() ?? '';

      final isOutdated = isVersionOutdated(currentVersion, latestVersion);

      if (!isOutdated) {
        if (!silent && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('แอปของคุณเป็นเวอร์ชันล่าสุดแล้ว (v$currentVersion)'),
            ),
          );
        }
        return;
      }

      // ถ้าเป็นอัปเดตแบบแนะนำ (ไม่บังคับ) และผู้ใช้เคยกดข้ามเวอร์ชันนี้ไปแล้วในรอบนี้
      if (!forceUpdate && _dismissedOptionalVersion == latestVersion) {
        return;
      }

      if (!context.mounted) return;

      _showUpdateDialog(
        context: context,
        currentVersion: currentVersion,
        latestVersion: latestVersion,
        downloadUrl: downloadUrl,
        forceUpdate: forceUpdate,
        changeLog: changeLog,
        releaseDate: releaseDate,
      );
    } catch (e) {
      debugPrint('[AppUpdateService] Check update error: $e');
      if (!silent && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('เกิดข้อผิดพลาดในการตรวจสอบอัปเดต')),
        );
      }
    } finally {
      _isCheckingUpdate = false;
    }
  }

  static void _showUpdateDialog({
    required BuildContext context,
    required String currentVersion,
    required String latestVersion,
    required String downloadUrl,
    required bool forceUpdate,
    required String changeLog,
    required String releaseDate,
  }) {
    _isDialogVisible = true;
    StreamSubscription<OtaEvent>? otaSub;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogCtx) {
        String progress = '0';
        bool isDownloading = false;
        String? otaError;

        return StatefulBuilder(
          builder: (ctx, setStateDialog) {
            return PopScope(
              canPop: !forceUpdate && !isDownloading,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop && !forceUpdate) {
                  _dismissedOptionalVersion = latestVersion;
                }
              },
              child: Dialog(
                backgroundColor: Colors.transparent,
                elevation: 0,
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 24,
                ),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 380),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.22),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ─── 1. Header Banner Gradient (โทนเดียวกับ WorkHeader และแดชบอร์ด) ───
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color(0xFF1E3A8A), // Deep Royal Navy
                              Color(0xFF2563EB), // Work Blue
                              Color(0xFF0EA5E9), // Work Sky
                            ],
                          ),
                        ),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              top: -24,
                              right: -14,
                              child: Container(
                                width: 90,
                                height: 90,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.12),
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: -22,
                              left: -12,
                              child: Container(
                                width: 70,
                                height: 70,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.14),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: const Center(
                                    child: Icon(
                                      Icons.rocket_launch_rounded,
                                      color: Color(0xFF2563EB),
                                      size: 26,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: forceUpdate
                                              ? const Color(0xFFFEF2F2).withValues(alpha: 0.95)
                                              : const Color(0xFFF0FDF4).withValues(alpha: 0.95),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          forceUpdate
                                              ? 'อัปเดตเวอร์ชันสำคัญ'
                                              : 'มีเวอร์ชันใหม่พร้อมใช้งาน',
                                          style: TextStyle(
                                            color: forceUpdate
                                                ? const Color(0xFFB91C1C)
                                                : const Color(0xFF15803D),
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      const Text(
                                        'Clock in TPS',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: -0.3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // ─── 2. ส่วนเนื้อหา Body ───
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // แถบแสดงเลขเวอร์ชัน
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: const Color(0xFFE2E8F0),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.tag_rounded,
                                        size: 16,
                                        color: Color(0xFF64748B),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'v$currentVersion',
                                        style: const TextStyle(
                                          color: Color(0xFF64748B),
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        child: Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 14,
                                          color: Color(0xFF94A3B8),
                                        ),
                                      ),
                                      Text(
                                        'v$latestVersion',
                                        style: const TextStyle(
                                          color: Color(0xFF2563EB),
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (releaseDate.isNotEmpty)
                                    Text(
                                      releaseDate,
                                      style: const TextStyle(
                                        color: Color(0xFF94A3B8),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                ],
                              ),
                            ),

                            // รายการอัปเดต (Change Log)
                            if (changeLog.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Row(
                                children: const [
                                  Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 15,
                                    color: Color(0xFF2563EB),
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    'มีอะไรใหม่ในเวอร์ชันนี้',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Container(
                                constraints:
                                    const BoxConstraints(maxHeight: 130),
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: SingleChildScrollView(
                                  child: Text(
                                    changeLog,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      height: 1.5,
                                      color: Color(0xFF334155),
                                    ),
                                  ),
                                ),
                              ),
                            ],

                            // สถานะดาวน์โหลด OTA
                            if (isDownloading) ...[
                              const SizedBox(height: 16),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'กำลังดาวน์โหลดและติดตั้ง...',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  Text(
                                    '$progress%',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF2563EB),
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value:
                                      (double.tryParse(progress) ?? 0) / 100.0,
                                  backgroundColor: const Color(0xFFE2E8F0),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    Color(0xFF2563EB),
                                  ),
                                  minHeight: 7,
                                ),
                              ),
                            ],

                            if (otaError != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                otaError!,
                                style: const TextStyle(
                                  color: Color(0xFFDC2626),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: () async {
                                  final uri = Uri.parse(downloadUrl);
                                  if (await canLaunchUrl(uri)) {
                                    await launchUrl(
                                      uri,
                                      mode: LaunchMode.externalApplication,
                                    );
                                  }
                                },
                                child: const Text(
                                  'แตะที่นี่เพื่อเปิดดาวน์โหลดผ่านเบราว์เซอร์',
                                  style: TextStyle(
                                    color: Color(0xFF2563EB),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],

                            // ─── 3. ปุ่มกดดำเนินการ (Gradient Action Button) ───
                            const SizedBox(height: 20),
                            Container(
                              width: double.infinity,
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: isDownloading
                                      ? [
                                          const Color(0xFF94A3B8),
                                          const Color(0xFF94A3B8),
                                        ]
                                      : [
                                          const Color(0xFF1E3A8A),
                                          const Color(0xFF2563EB),
                                        ],
                                ),
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: isDownloading
                                    ? []
                                    : [
                                        BoxShadow(
                                          color: const Color(0xFF2563EB)
                                              .withValues(alpha: 0.32),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                              ),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: isDownloading
                                      ? null
                                      : () async {
                                          if (kIsWeb ||
                                              defaultTargetPlatform ==
                                                  TargetPlatform.iOS) {
                                            if (downloadUrl.isNotEmpty) {
                                              final uri = Uri.parse(
                                                downloadUrl,
                                              );
                                              if (await canLaunchUrl(uri)) {
                                                await launchUrl(
                                                  uri,
                                                  mode: LaunchMode
                                                      .externalApplication,
                                                );
                                              }
                                            }
                                            if (!forceUpdate &&
                                                dialogCtx.mounted) {
                                              _dismissedOptionalVersion =
                                                  latestVersion;
                                              Navigator.of(dialogCtx).pop();
                                            }
                                            return;
                                          }

                                          // สำหรับ Android: ดาวน์โหลด OTA หรือเปิดลิงก์
                                          if (downloadUrl.isEmpty) return;

                                          setStateDialog(() {
                                            isDownloading = true;
                                            progress = '0';
                                            otaError = null;
                                          });

                                          try {
                                            await otaSub?.cancel();
                                            otaSub = OtaUpdate()
                                                .execute(
                                                  downloadUrl,
                                                  destinationFilename:
                                                      'hr_management_$latestVersion.apk',
                                                )
                                                .listen(
                                                  (OtaEvent event) {
                                                    if (!dialogCtx.mounted) {
                                                      return;
                                                    }
                                                    if (event.status ==
                                                        OtaStatus.DOWNLOADING) {
                                                      setStateDialog(() {
                                                        progress =
                                                            event.value ??
                                                            progress;
                                                      });
                                                    } else if (event.status ==
                                                            OtaStatus
                                                                .INSTALLING ||
                                                        event.status ==
                                                            OtaStatus
                                                                .INSTALLATION_DONE) {
                                                      if (!forceUpdate &&
                                                          dialogCtx.mounted) {
                                                        Navigator.of(
                                                          dialogCtx,
                                                        ).pop();
                                                      } else {
                                                        setStateDialog(() {
                                                          isDownloading = false;
                                                        });
                                                      }
                                                    } else if (event.status ==
                                                            OtaStatus
                                                                .PERMISSION_NOT_GRANTED_ERROR ||
                                                        event.status ==
                                                            OtaStatus
                                                                .INTERNAL_ERROR ||
                                                        event.status ==
                                                            OtaStatus
                                                                .DOWNLOAD_ERROR) {
                                                      setStateDialog(() {
                                                        isDownloading = false;
                                                        otaError =
                                                            'ดาวน์โหลดไม่สำเร็จ กรุณากดปุ่มเปิดดาวน์โหลดผ่านเบราว์เซอร์';
                                                      });
                                                    }
                                                  },
                                                  onError: (dynamic err) {
                                                    if (!dialogCtx.mounted) {
                                                      return;
                                                    }
                                                    setStateDialog(() {
                                                      isDownloading = false;
                                                      otaError =
                                                          'เกิดข้อผิดพลาดในการอัปเดต: $err';
                                                    });
                                                  },
                                                );
                                          } catch (e) {
                                            if (!dialogCtx.mounted) return;
                                            setStateDialog(() {
                                              isDownloading = false;
                                              otaError =
                                                  'ไม่สามารถดาวน์โหลดได้อัตโนมัติ: $e';
                                            });
                                          }
                                        },
                                  child: Center(
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          isDownloading
                                              ? Icons.sync_rounded
                                              : Icons.cloud_download_rounded,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          isDownloading
                                              ? 'กำลังดาวน์โหลด...'
                                              : 'อัปเดตทันที',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // ปุ่มข้ามไปก่อน (กรณีไม่บังคับอัปเดต)
                            if (!forceUpdate && !isDownloading) ...[
                              const SizedBox(height: 8),
                              Center(
                                child: TextButton(
                                  onPressed: () {
                                    _dismissedOptionalVersion = latestVersion;
                                    Navigator.of(dialogCtx).pop();
                                  },
                                  child: const Text(
                                    'ข้ามไปก่อน',
                                    style: TextStyle(
                                      color: Color(0xFF64748B),
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      _isDialogVisible = false;
      otaSub?.cancel();
    });
  }
}
