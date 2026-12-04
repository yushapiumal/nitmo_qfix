import 'dart:convert';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Shared helper and UI widgets for the Admin Approval workflow across
/// Add/Edit Item, Stock In/Out, and Mobile Dash screens.
class AdminApprovalHelper {
  static const String _rtdbHost = 'queuefix-d8ec5-default-rtdb.firebaseio.com';

  /// Returns true if the item map currently has an active admin approval flag.
  static bool isPending(Map? item) {
    if (item == null) return false;
    final raw = item['need_admin_approval'];
    if (raw is bool) return raw;
    if (raw is String) return raw.trim().toLowerCase() == 'true';
    if (raw is num) return raw != 0;
    return false;
  }

  /// Returns the trimmed admin approval comment if present.
  static String getComment(Map? item) {
    if (item == null) return '';
    return (item['admin_approval_comment'] ?? '').toString().trim();
  }

  /// Returns who requested admin approval if present.
  static String getRequestedBy(Map? item) {
    if (item == null) return '';
    return (item['admin_approval_requested_by'] ?? '').toString().trim();
  }

  /// Builds the database fields map when flagging an item for admin approval.
  static Map<String, dynamic> buildFlagPayload({
    required String comment,
    required String requestedBy,
  }) {
    return {
      'need_admin_approval': true,
      'admin_approval_comment': comment.trim(),
      'admin_approval_requested_by': requestedBy.trim(),
      'admin_approval_requested_at': DateTime.now().millisecondsSinceEpoch,
    };
  }

  /// Saves (PUT) or updates (PATCH) a single item in Firebase RTDB using the
  /// fast REST API first, with Firebase SDK fallback. Avoids WebSocket stalls.
  static Future<bool> saveItemToRtdb({
    required String itemKey,
    required Map<String, dynamic> data,
    required bool isEdit,
  }) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return false;

    final Map<String, dynamic> sanitized = Map<String, dynamic>.from(data);
    final uri = Uri.https(_rtdbHost, '/vijaya_holding/items/$cleanKey.json');

    try {
      final resp = isEdit
          ? await http
              .patch(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode(sanitized),
              )
              .timeout(const Duration(seconds: 10))
          : await http
              .put(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode(sanitized),
              )
              .timeout(const Duration(seconds: 10));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return true;
      }
    } catch (e) {
      debugPrint('RTDB REST save notice for $cleanKey: $e');
    }

    // Fallback to Firebase RTDB SDK
    try {
      final ref = FirebaseDatabase.instance
          .ref('vijaya_holding/items')
          .child(cleanKey);
      if (isEdit) {
        await ref.update(sanitized).timeout(const Duration(seconds: 8));
      } else {
        await ref.set(sanitized).timeout(const Duration(seconds: 8));
      }
      return true;
    } catch (e) {
      debugPrint('RTDB SDK save fallback error for $cleanKey: $e');
      return false;
    }
  }

  /// Fetches a single item via lightweight RTDB REST GET (~1 KB).
  static Future<Map<String, dynamic>?> fetchItemFromRtdb(String itemKey) async {
    final cleanKey = itemKey.trim();
    if (cleanKey.isEmpty) return null;
    try {
      final uri = Uri.https(_rtdbHost, '/vijaya_holding/items/$cleanKey.json');
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body);
        if (decoded is Map) {
          final item = Map<String, dynamic>.from(decoded);
          item['_key'] = cleanKey;
          item['photo_url'] = (item['photo_url'] ?? '').toString();
          return item;
        }
      }
    } catch (e) {
      debugPrint('RTDB single item fetch notice for $cleanKey: $e');
    }
    return null;
  }
}

/// Prominent banner displayed at the top of Item Details, Edit Item, and
/// Stock In/Out views when an item still has an active Admin Approval flag.
class AdminApprovalPendingBanner extends StatelessWidget {
  final String comment;
  final String requestedBy;
  final EdgeInsetsGeometry? margin;

  const AdminApprovalPendingBanner({
    super.key,
    this.comment = '',
    this.requestedBy = '',
    this.margin,
  });

  factory AdminApprovalPendingBanner.fromItem(
    Map? item, {
    EdgeInsetsGeometry? margin,
  }) {
    return AdminApprovalPendingBanner(
      comment: AdminApprovalHelper.getComment(item),
      requestedBy: AdminApprovalHelper.getRequestedBy(item),
      margin: margin,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: margin ?? const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber.shade700, width: 1.4),
        boxShadow: [
          BoxShadow(
            color: Colors.amber.withValues(alpha: 0.14),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.amber.shade700,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.admin_panel_settings_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Admin Approval Pending',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.amber.shade900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Admin approval flag has not been removed yet.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Colors.brown.shade800,
                  ),
                ),
                if (comment.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Text(
                      'Comment: $comment',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.brown.shade900,
                      ),
                    ),
                  ),
                ],
                if (requestedBy.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Requested by: $requestedBy',
                    style: TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: Colors.brown.shade600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact icon-only indicator shown on item cards in Mobile Dash and Stock In/Out lists
/// when an item's admin approval flag has not been removed yet.
class AdminApprovalCardBadge extends StatelessWidget {
  final String comment;

  const AdminApprovalCardBadge({
    super.key,
    this.comment = '',
  });

  @override
  Widget build(BuildContext context) {
    final tooltipMsg = comment.isNotEmpty
        ? 'Admin Approval Pending: $comment'
        : 'Admin Approval Pending';
    return Tooltip(
      message: tooltipMsg,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.amber.shade100,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.amber.shade700, width: 1.2),
        ),
        child: Icon(
          Icons.hourglass_top_rounded,
          size: 15,
          color: Colors.amber.shade900,
        ),
      ),
    );
  }
}

/// Checkbox ("Need Admin Approval") placed before form text fields.
/// Checking it smoothly pops open an optional Comment text field.
class AdminApprovalCheckboxSection extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final TextEditingController commentController;
  final bool enabled;
  final EdgeInsetsGeometry? margin;

  const AdminApprovalCheckboxSection({
    super.key,
    required this.value,
    required this.onChanged,
    required this.commentController,
    this.enabled = true,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin ?? EdgeInsets.zero,
      decoration: BoxDecoration(
        color: value ? Colors.amber.shade50 : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: value ? Colors.amber.shade600 : Colors.grey.shade300,
          width: value ? 1.4 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: enabled ? () => onChanged(!value) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Checkbox(
                    value: value,
                    activeColor: Colors.amber.shade800,
                    onChanged: enabled ? (v) => onChanged(v ?? false) : null,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 18,
                    color: value ? Colors.amber.shade900 : Colors.grey.shade700,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Need Admin Approval',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: value ? Colors.amber.shade900 : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState:
                value ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: TextField(
                controller: commentController,
                enabled: enabled,
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Comment (Optional)',
                  hintText: 'Enter comment for admin approval...',
                  prefixIcon: Icon(
                    Icons.comment_outlined,
                    size: 20,
                    color: Colors.amber.shade900,
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        BorderSide(color: Colors.amber.shade800, width: 1.6),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
