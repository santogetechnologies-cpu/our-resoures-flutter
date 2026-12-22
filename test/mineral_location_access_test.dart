import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/core/services/mineral_access_service.dart';
import 'package:flutter_app/features/materials/mineral_location_dialogs.dart';

void main() {
  group('11 Minerals Asset Generalized Coordinates & Redaction', () {
    test(
      'All 11 Minerals rows have isExactHidden=true & locationKey, while 30 unrestricted minerals remain untouched',
      () {
        final jsonFile = File('assets/data/materials.json');
        expect(jsonFile.existsSync(), isTrue);

        final List<dynamic> rows =
            jsonDecode(jsonFile.readAsStringSync()) as List<dynamic>;
        expect(rows.length, 4608);

        const restrictedSet = MineralAccessService.defaultRestrictedMinerals;
        expect(restrictedSet.length, 11);

        int restrictedCount = 0;
        int unrestrictedCount = 0;
        final seenKeys = <String>{};

        for (final item in rows.cast<Map<String, dynamic>>()) {
          final nameEn = item['nameEn']?.toString() ?? '';
          if (restrictedSet.contains(nameEn)) {
            restrictedCount++;
            expect(item['isExactHidden'], isTrue,
                reason: 'Expected isExactHidden=true for $nameEn');
            final locationKey = item['locationKey']?.toString() ?? '';
            expect(locationKey.isNotEmpty, isTrue,
                reason: 'Expected non-empty locationKey for $nameEn');
            expect(seenKeys.add(locationKey), isTrue,
                reason: 'Duplicate locationKey $locationKey');
            expect(item['lat'], isA<num>());
            expect(item['lon'], isA<num>());
          } else {
            unrestrictedCount++;
            expect(item.containsKey('isExactHidden'), isFalse,
                reason: 'Unrestricted mineral $nameEn must stay untouched');
          }
        }

        expect(restrictedCount, 2357);
        expect(unrestrictedCount, 2251);
      },
    );

    test(
      'Generalized coordinates in materials.json differ from seeded exact coordinates in migration 003',
      () {
        final sqlFile = File(
            'supabase/migrations/003_mineral_location_access_system.sql');
        expect(sqlFile.existsSync(), isTrue);

        final sql = sqlFile.readAsStringSync();
        final sectionIdx =
            sql.indexOf('INSERT INTO public.restricted_mineral_exact_coordinates');
        expect(sectionIdx, isNonNegative);
        final match = RegExp(
          r"\('([^']+)',\s*([0-9.-]+),\s*([0-9.-]+)\)",
        ).firstMatch(sql.substring(sectionIdx));
        expect(match, isNotNull,
            reason: 'Expected seeded coordinate tuples in 003 SQL');

        final seededKey = match!.group(1)!;
        final exactLat = double.parse(match.group(2)!);
        final exactLon = double.parse(match.group(3)!);

        final rows = jsonDecode(
            File('assets/data/materials.json').readAsStringSync())
            as List<dynamic>;
        final matchingAssetRow = rows.cast<Map<String, dynamic>>().firstWhere(
              (r) => r['locationKey'] == seededKey,
            );
        final approxLat = (matchingAssetRow['lat'] as num).toDouble();
        final approxLon = (matchingAssetRow['lon'] as num).toDouble();

        final dist =
            (exactLat - approxLat).abs() + (exactLon - approxLon).abs();
        expect(dist, greaterThan(0.05),
            reason:
                'Public asset coords must be meaningfully coarsened vs exact DB coords');
      },
    );
  });

  group('Location Access Models & Snapshot Metrics', () {
    test('LocationAccessRequestRecord.fromJson parses full payload safely', () {
      final record = LocationAccessRequestRecord.fromJson({
        'id': 'req-1234',
        'user_id': 'user-9999',
        'user_name': 'Faisal Al-Harbi',
        'user_email': 'faisal@example.com',
        'mineral_key': 'Gold',
        'location_key': 'Gold|Riyadh|Ad Dawadimi|0',
        'location_name': 'Ad Dawadimi',
        'region': 'Riyadh',
        'request_notes': 'Geological exploration verification',
        'status': 'Pending',
        'admin_response': null,
        'requested_at': '2026-12-10T08:30:00Z',
        'reviewed_at': null,
        'reviewed_by': null,
      });

      expect(record.id, 'req-1234');
      expect(record.userName, 'Faisal Al-Harbi');
      expect(record.mineralKey, 'Gold');
      expect(record.locationKey, 'Gold|Riyadh|Ad Dawadimi|0');
      expect(record.status, 'Pending');
      expect(record.reviewedAt, isNull);
    });

    test('LocationAccessLogRecord.fromJson parses audit event fields', () {
      final log = LocationAccessLogRecord.fromJson({
        'id': 'log-1',
        'request_id': 'req-1234',
        'user_id': 'user-9999',
        'user_name': 'Faisal Al-Harbi',
        'user_email': 'faisal@example.com',
        'mineral_key': 'Copper',
        'location_key': 'Copper|Makkah|Mahd Ad Dhahab|1',
        'action': 'Approved',
        'created_at': '2026-12-10T09:00:00Z',
      });

      expect(log.action, 'Approved');
      expect(log.mineralKey, 'Copper');
      expect(log.userName, 'Faisal Al-Harbi');
    });

    test('AdminDashboardSnapshot computes pendingLocationRequests accurately',
        () {
      final snapshot = AdminDashboardSnapshot(
        minerals: const [],
        requests: const [],
        passkeys: const [],
        locationRequests: [
          LocationAccessRequestRecord(
            id: '1',
            userId: 'u1',
            userName: 'A',
            userEmail: 'a@test.com',
            mineralKey: 'Gold',
            locationKey: 'k1',
            locationName: 'Loc 1',
            region: 'R1',
            status: 'Pending',
            requestedAt: DateTime.utc(2026, 12, 10),
          ),
          LocationAccessRequestRecord(
            id: '2',
            userId: 'u2',
            userName: 'B',
            userEmail: 'b@test.com',
            mineralKey: 'Zinc',
            locationKey: 'k2',
            locationName: 'Loc 2',
            region: 'R2',
            status: 'Approved',
            requestedAt: DateTime.utc(2026, 12, 10),
          ),
          LocationAccessRequestRecord(
            id: '3',
            userId: 'u3',
            userName: 'C',
            userEmail: 'c@test.com',
            mineralKey: 'Copper',
            locationKey: 'k3',
            locationName: 'Loc 3',
            region: 'R3',
            status: 'Revoked',
            requestedAt: DateTime.utc(2026, 12, 10),
          ),
        ],
      );

      expect(snapshot.pendingLocationRequests, 1);
    });

    test('No-login guest validation, MineralAccessGateResult & EmailNotificationLogRecord work accurately',
        () {
      expect(MineralAccessService.isValidPhoneNumber('+966 50 123 4567'), isTrue);
      expect(MineralAccessService.isValidPhoneNumber('0501234567'), isTrue);
      expect(MineralAccessService.isValidPhoneNumber('12345'), isFalse);
      expect(MineralAccessService.isValidPhoneNumber('abc1234567'), isFalse);

      expect(MineralAccessService.emailRegex.hasMatch('visitor@company.com'), isTrue);
      expect(MineralAccessService.emailRegex.hasMatch('bad-email'), isFalse);

      final gateLocked = MineralAccessGateResult.fromJson({
        'authorized': false,
        'status': 'PasskeyRequired',
        'mineral_key': 'Gold',
        'passkey_required': true,
        'default_location_key': 'Gold_0001',
      });
      expect(gateLocked.authorized, isFalse);
      expect(gateLocked.status, 'PasskeyRequired');
      expect(gateLocked.passkeyRequired, isTrue);

      final gateUnlocked = MineralAccessGateResult.fromJson({
        'authorized': true,
        'status': 'Approved',
        'mineral_key': 'Gold',
        'passkey_hint': '••••-A7K9',
        'passkey_expires_at': '2027-01-10T05:00:00Z',
      });
      expect(gateUnlocked.authorized, isTrue);
      expect(gateUnlocked.status, 'Approved');
      expect(gateUnlocked.passkeyHint, '••••-A7K9');

      final reqPasskey = LocationAccessRequestRecord.fromJson({
        'id': 'req-pk-1',
        'user_id': null,
        'user_name': 'Sami',
        'user_email': 'sami@example.com',
        'mobile_number': '+966509998877',
        'mineral_key': 'Gold',
        'location_key': 'Gold_0001',
        'location_name': 'Mahd Ad Dhahab',
        'region': 'Al Madinah',
        'status': 'Approved',
        'requires_passkey': true,
        'passkey_id': 'pk-1',
        'requested_at': '2026-12-11T05:00:00Z',
        '_passkey': {
          'passkey_hint': '••••-A7K9',
          'status': 'Active',
          'expires_at': '2027-01-10T05:00:00Z',
        },
      });
      expect(reqPasskey.userId, '');
      expect(reqPasskey.needsPasskeyActivation, isTrue);
      expect(reqPasskey.passkeyHint, '••••-A7K9');
      expect(reqPasskey.effectiveMinerals, ['Gold']);

      final combinedReq = LocationAccessRequestRecord.fromJson({
        'id': 'req-combined-1',
        'user_id': null,
        'user_name': 'Aswin',
        'user_email': 'aswin@example.com',
        'mobile_number': '+966501112233',
        'mineral_key': 'Gold',
        'requested_minerals': ['Gold', 'Limestone', 'Zinc', 'Copper'],
        'location_key': 'Gold_0001',
        'location_name': 'Mahd Ad Dhahab',
        'region': 'Al Madinah',
        'request_notes': 'Mineral exploration and research',
        'status': 'Approved',
        'requires_passkey': true,
        'passkey_id': 'pk-combined-1',
        'requested_at': '2026-12-22T08:00:00Z',
        '_passkey': {
          'passkey_hint': '••••-Z9Q2',
          'status': 'Active',
          'expires_at': '2027-01-22T08:00:00Z',
        },
      });
      expect(combinedReq.effectiveMinerals, [
        'Gold',
        'Limestone',
        'Zinc',
        'Copper',
      ]);
      expect(combinedReq.passkeyHint, '••••-Z9Q2');

      final emailLog = EmailNotificationLogRecord.fromJson({
        'id': 'em-1',
        'event_type': 'MINERAL_REQUEST_APPROVED_PASSKEY',
        'recipient_email': 'sami@example.com',
        'subject': 'Your 11 Minerals Access Has Been Approved',
        'status': 'Sent',
        'provider_message_id': 're_msg_123',
        'created_at': '2026-12-11T05:10:00Z',
      });
      expect(emailLog.status, 'Sent');
      expect(emailLog.providerMessageId, 're_msg_123');

      final snap = AdminDashboardSnapshot(
        minerals: const [],
        requests: const [],
        passkeys: const [],
        locationRequests: [reqPasskey],
        emailLogs: [
          emailLog,
          EmailNotificationLogRecord(
            id: 'em-2',
            eventType: 'MINERAL_REQUEST_REJECTED',
            recipientEmail: 'rejected@example.com',
            subject: '11 Minerals Access Request Update',
            status: 'Failed',
            errorMessage: 'SMTP error',
            createdAt: DateTime.utc(2026, 12, 11),
          ),
        ],
      );
      expect(snap.approvedLocationRequests, 1);
      expect(snap.failedEmailLogsCount, 1);
    });
  });

  group('No-Login Passkey Gate Dialog & Status Pill UI', () {
    testWidgets(
      'MineralAccessGateDialog renders Passkey & Request Access tabs without any customer login',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: MineralAccessGateDialog(
                mineralKey: 'Gold',
                mineralDisplayName: 'الذهب (Gold)',
                initialGate: MineralAccessGateResult(
                  authorized: false,
                  status: 'PasskeyRequired',
                  mineralKey: 'Gold',
                  passkeyRequired: true,
                ),
              ),
            ),
          ),
        );

        expect(find.text('11 Minerals — Secure Access'), findsOneWidget);
        expect(find.text('Enter Your Access Passkey'), findsOneWidget);
        expect(find.text('Verify & Continue'), findsOneWidget);
        expect(find.text('Sign In'), findsNothing);
        expect(find.text('Create Account'), findsNothing);

        await tester.tap(find.text('Request Access').first);
        await tester.pumpAndSettle();

        expect(find.text('Full Name *'), findsOneWidget);
        expect(find.text('Phone Number *'), findsOneWidget);
        expect(find.text('Email Address *'), findsOneWidget);
        expect(find.text('Minerals Included (1/11)'), findsOneWidget);

        // Select 3 more minerals (Limestone, Zinc, Copper) alongside Gold -> 4/11
        for (final label in ['(Limestone)', '(Zinc)', '(Copper)']) {
          final target = find.textContaining(label);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        expect(find.text('Minerals Included (4/11)'), findsOneWidget);
      },
    );

    testWidgets(
      'buildLocationStatusPill renders Pending, Approved, Rejected, Revoked with correct colors',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  buildLocationStatusPill('Pending'),
                  buildLocationStatusPill('Approved'),
                  buildLocationStatusPill('Rejected'),
                  buildLocationStatusPill('Revoked'),
                ],
              ),
            ),
          ),
        );

        expect(find.text('Pending'), findsOneWidget);
        expect(find.text('Approved'), findsOneWidget);
        expect(find.text('Rejected'), findsOneWidget);
        expect(find.text('Revoked'), findsOneWidget);

        final pendingText = tester.widget<Text>(find.text('Pending'));
        final approvedText = tester.widget<Text>(find.text('Approved'));
        final rejectedText = tester.widget<Text>(find.text('Rejected'));
        final revokedText = tester.widget<Text>(find.text('Revoked'));

        expect(pendingText.style?.color, const Color(0xFFC2410C)); // Orange
        expect(approvedText.style?.color, const Color(0xFF15803D)); // Green
        expect(rejectedText.style?.color, const Color(0xFFB91C1C)); // Red
        expect(revokedText.style?.color, const Color(0xFF475569)); // Grey
      },
    );

    test(
      'MineralAccessService.isValidPasskeyFormat validates real passkeys and blocks empty/invalid ones',
      () {
        expect(
          MineralAccessService.isValidPasskeyFormat('ALM-9826-SW56-KPGU'),
          isTrue,
        );
        expect(
          MineralAccessService.isValidPasskeyFormat(' alm-9826-sw56-kpgu '),
          isTrue,
        );
        expect(MineralAccessService.isValidPasskeyFormat(''), isFalse);
        expect(MineralAccessService.isValidPasskeyFormat('   '), isFalse);
        expect(MineralAccessService.isValidPasskeyFormat('abc'), isFalse);
        expect(
          MineralAccessService.isValidPasskeyFormat('ALM-XXXX-XXXX-XXXX'),
          isFalse,
        );
        expect(
          MineralAccessService.isValidPasskeyFormat('not a passkey!'),
          isFalse,
        );
      },
    );

    testWidgets(
      'Copy Passkey button validates input, copies exact passkey, shows Copied! and success message',
      (WidgetTester tester) async {
        String? clipboardText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall call) async {
            if (call.method == 'Clipboard.setData') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              clipboardText = args['text']?.toString();
            } else if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': clipboardText};
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: MineralAccessGateDialog(
                mineralKey: 'Gold',
                mineralDisplayName: 'الذهب (Gold)',
                initialGate: MineralAccessGateResult(
                  authorized: false,
                  status: 'PasskeyRequired',
                  mineralKey: 'Gold',
                  passkeyRequired: true,
                ),
              ),
            ),
          ),
        );

        expect(find.text('Copy Passkey'), findsOneWidget);

        // 1. Prevent copying empty passkey
        await tester.tap(find.text('Copy Passkey'));
        await tester.pump();
        expect(clipboardText, isNull);
        expect(find.text('Copied!'), findsNothing);
        expect(
          find.text('Please enter a passkey before copying.'),
          findsOneWidget,
        );

        // 2. Prevent copying invalid passkey
        await tester.enterText(find.byType(TextField), 'bad');
        await tester.pump();
        await tester.tap(find.text('Copy Passkey'));
        await tester.pump();
        expect(clipboardText, isNull);
        expect(find.text('Copied!'), findsNothing);
        expect(
          find.text(
            'Invalid passkey format. Expected format: ALM-XXXX-XXXX-XXXX.',
          ),
          findsOneWidget,
        );

        // 3. Copy exact approved passkey and verify Copied! + success message
        const emailPasskey = 'ALM-9826-SW56-KPGU';
        await tester.enterText(find.byType(TextField), emailPasskey);
        await tester.pump();
        await tester.tap(find.text('Copy Passkey'));
        await tester.pump();

        expect(clipboardText, emailPasskey);
        expect(find.text('Copied!'), findsOneWidget);
        expect(find.text('Passkey copied successfully!'), findsOneWidget);

        // Allow 3-second temporary button state timer to settle cleanly
        await tester.pump(const Duration(seconds: 3));
        expect(find.text('Copy Passkey'), findsOneWidget);
      },
    );
  });
}
