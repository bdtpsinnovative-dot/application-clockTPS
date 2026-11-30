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
            final primaryColor = forceUpdate
                ? const Color(0xFFDC2626)
                : const Color(0xFF0080FF);

            return PopScope(
              canPop: !forceUpdate && !isDownloading,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop && !forceUpdate) {
                  _dismissedOptionalVersion = latestVersion;
                }
              },
              child: AlertDialog(
                backgroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                actionsPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: primaryColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        forceUpdate
                            ? Icons.warning_amber_rounded
                            : Icons.system_update_rounded,
                        color: primaryColor,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        forceUpdate
                            ? 'จำเป็นต้องอัปเดตแอป'
                            : 'มีเวอร์ชันใหม่ให้อัปเดต',
                        style: const TextStyle(
                          color: Color(0xFF0F172A),
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Text(
                            'v$currentVersion → v$latestVersion',
                            style: TextStyle(
                              color: primaryColor,
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (releaseDate.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              releaseDate,
                              style: const TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 12,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (changeLog.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      const Text(
                        'รายละเอียดการปรับปรุง:',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 140),
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: SingleChildScrollView(
                          child: Text(
                            changeLog,
                            style: const TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: Color(0xFF475569),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (isDownloading) ...[
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'กำลังดาวน์โหลดไฟล์ติดตั้ง...',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            '$progress%',
                            style: TextStyle(
                              fontSize: 12,
                              color: primaryColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: (double.tryParse(progress) ?? 0) / 100.0,
                          backgroundColor: const Color(0xFFE2E8F0),
                          valueColor: AlwaysStoppedAnimation<Color>(primaryColor),
                          minHeight: 8,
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
                    ],
                  ],
                ),
                actions: [
                  if (!forceUpdate && !isDownloading)
                    TextButton(
                      onPressed: () {
                        _dismissedOptionalVersion = latestVersion;
                        Navigator.of(dialogCtx).pop();
                      },
                      child: const Text(
                        'ข้ามไปก่อน',
                        style: TextStyle(
                          color: Color(0xFF64748B),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  if (otaError != null && !isDownloading)
                    TextButton(
                      onPressed: () async {
                        final uri = Uri.parse(downloadUrl);
                        if (await canLaunchUrl(uri)) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      child: const Text(
                        'เปิดดาวน์โหลดผ่านเว็บ',
                        style: TextStyle(color: Color(0xFF0080FF)),
                      ),
                    ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDownloading
                          ? const Color(0xFF94A3B8)
                          : primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                    ),
                    onPressed: isDownloading
                        ? null
                        : () async {
                            if (kIsWeb || defaultTargetPlatform == TargetPlatform.iOS) {
                              if (downloadUrl.isNotEmpty) {
                                final uri = Uri.parse(downloadUrl);
                                if (await canLaunchUrl(uri)) {
                                  await launchUrl(
                                    uri,
                                    mode: LaunchMode.externalApplication,
                                  );
                                }
                              }
                              if (!forceUpdate && dialogCtx.mounted) {
                                _dismissedOptionalVersion = latestVersion;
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
                                      if (!dialogCtx.mounted) return;
                                      if (event.status == OtaStatus.DOWNLOADING) {
                                        setStateDialog(() {
                                          progress = event.value ?? progress;
                                        });
                                      } else if (event.status ==
                                              OtaStatus.INSTALLING ||
                                          event.status ==
                                              OtaStatus.INSTALLATION_DONE) {
                                        if (!forceUpdate && dialogCtx.mounted) {
                                          Navigator.of(dialogCtx).pop();
                                        } else {
                                          setStateDialog(() {
                                            isDownloading = false;
                                          });
                                        }
                                      } else if (event.status ==
                                              OtaStatus.PERMISSION_NOT_GRANTED_ERROR ||
                                          event.status ==
                                              OtaStatus.INTERNAL_ERROR ||
                                          event.status ==
                                              OtaStatus.DOWNLOAD_ERROR) {
                                        setStateDialog(() {
                                          isDownloading = false;
                                          otaError =
                                              'ดาวน์โหลดไม่สำเร็จ กรุณากดปุ่มเปิดดาวน์โหลดผ่านเว็บด้านล่าง';
                                        });
                                      }
                                    },
                                    onError: (dynamic err) {
                                      if (!dialogCtx.mounted) return;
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
                    child: Text(
                      isDownloading ? 'กำลังอัปเดต...' : 'อัปเดตทันที',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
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
