import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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

    test('AdminManagedUser.fromJson & snapshot user KPI counts work accurately',
        () {
      final activeCustomer = AdminManagedUser.fromJson({
        'user_id': 'u1',
        'email': 'customer@example.com',
        'full_name': 'Faisal',
        'mobile_number': '+966501112233',
        'is_admin': false,
        'email_confirmed_at': '2026-12-01T00:00:00Z',
        'created_at': '2026-12-01T00:00:00Z',
        'total_requests': 4,
        'pending_requests': 1,
        'approved_requests': 2,
      });
      final unverifiedCustomer = AdminManagedUser.fromJson({
        'user_id': 'u2',
        'email': 'new@example.com',
        'full_name': 'Noura',
        'is_admin': false,
        'created_at': '2026-12-05T00:00:00Z',
      });
      final suspendedAdmin = AdminManagedUser.fromJson({
        'user_id': 'u3',
        'email': 'admin2@example.com',
        'full_name': 'Admin Two',
        'is_admin': true,
        'admin_role': 'admin',
        'email_confirmed_at': '2026-12-01T00:00:00Z',
        'banned_until': '2099-12-31T23:59:59Z',
        'created_at': '2026-12-01T00:00:00Z',
      });

      expect(activeCustomer.accountStatusLabel, 'Active');
      expect(activeCustomer.roleLabel, 'Customer');
      expect(activeCustomer.mobileNumber, '+966501112233');
      expect(unverifiedCustomer.accountStatusLabel, 'Unverified');
      expect(suspendedAdmin.accountStatusLabel, 'Suspended');
      expect(suspendedAdmin.roleLabel, 'Admin');

      final snap = AdminDashboardSnapshot(
        minerals: const [],
        requests: const [],
        passkeys: const [],
        users: [activeCustomer, unverifiedCustomer, suspendedAdmin],
      );
      expect(snap.totalUsersCount, 3);
      expect(snap.activeUsersCount, 1);
      expect(snap.unverifiedUsersCount, 1);
      expect(snap.suspendedUsersCount, 1);
      expect(snap.adminsCount, 1);
    });

    test(
      'Registration approval statuses, passkey flags & EmailNotificationLogRecord parse accurately',
      () {
        final pendingCustomer = AdminManagedUser.fromJson({
          'user_id': 'u4',
          'email': 'pending@example.com',
          'full_name': 'Sami',
          'mobile_number': '+966509998877',
          'is_admin': false,
          'approval_status': 'Pending',
          'email_confirmed_at': '2026-12-11T05:00:00Z',
          'created_at': '2026-12-11T05:00:00Z',
        });
        final rejectedCustomer = AdminManagedUser.fromJson({
          'user_id': 'u5',
          'email': 'rejected@example.com',
          'full_name': 'Tariq',
          'is_admin': false,
          'approval_status': 'Rejected',
          'rejection_reason': 'Incomplete verification documents',
          'email_confirmed_at': '2026-12-11T05:00:00Z',
          'created_at': '2026-12-11T05:00:00Z',
        });

        expect(pendingCustomer.accountStatusLabel, 'Pending');
        expect(pendingCustomer.isPendingApproval, isTrue);
        expect(rejectedCustomer.accountStatusLabel, 'Rejected');
        expect(rejectedCustomer.isRejectedCustomer, isTrue);
        expect(rejectedCustomer.rejectionReason,
            'Incomplete verification documents');

        final reqPasskey = LocationAccessRequestRecord.fromJson({
          'id': 'req-pk-1',
          'user_id': 'u4',
          'user_name': 'Sami',
          'user_email': 'pending@example.com',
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
        expect(reqPasskey.needsPasskeyActivation, isTrue);
        expect(reqPasskey.passkeyHint, '••••-A7K9');

        final emailLog = EmailNotificationLogRecord.fromJson({
          'id': 'em-1',
          'event_type': 'MINERAL_REQUEST_APPROVED_PASSKEY',
          'recipient_email': 'pending@example.com',
          'subject': 'Your 11 Minerals Access Request Has Been Approved',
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
          users: [pendingCustomer, rejectedCustomer],
          locationRequests: [reqPasskey],
          emailLogs: [
            emailLog,
            EmailNotificationLogRecord(
              id: 'em-2',
              eventType: 'CUSTOMER_REJECTED',
              recipientEmail: 'rejected@example.com',
              subject: 'Rejected',
              status: 'Failed',
              errorMessage: 'SMTP error',
              createdAt: DateTime.utc(2026, 12, 11),
            ),
          ],
        );
        expect(snap.totalCustomersCount, 2);
        expect(snap.pendingRegistrationCount, 1);
        expect(snap.rejectedCustomersCount, 1);
        expect(snap.approvedLocationRequests, 1);
        expect(snap.failedEmailLogsCount, 1);
      },
    );
  });

  group('Status Pill UI Specification', () {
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
  });
}
