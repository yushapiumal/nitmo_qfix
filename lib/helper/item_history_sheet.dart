import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:qfix_nitmo_new/helper/stock_log_helper.dart';

/// Reusable widget showing the complete Stock IN / OUT movement history for a
/// single item, including the authenticated user who performed each action.
class ItemStockHistoryList extends StatefulWidget {
  final String itemKey;
  final int? maxItems;
  final bool shrinkWrap;
  final ScrollPhysics? physics;

  const ItemStockHistoryList({
    super.key,
    required this.itemKey,
    this.maxItems,
    this.shrinkWrap = true,
    this.physics = const NeverScrollableScrollPhysics(),
  });

  @override
  State<ItemStockHistoryList> createState() => _ItemStockHistoryListState();
}

class _ItemStockHistoryListState extends State<ItemStockHistoryList> {
  late Future<List<Map<String, dynamic>>> _historyFuture;

  @override
  void initState() {
    super.initState();
    _historyFuture = StockLogHelper.getItemStockHistory(widget.itemKey);
  }

  @override
  void didUpdateWidget(covariant ItemStockHistoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemKey != widget.itemKey) {
      _historyFuture = StockLogHelper.getItemStockHistory(widget.itemKey);
    }
  }

  String _formatDate(dynamic ts) {
    int ms = 0;
    if (ts is num) {
      ms = ts.toInt();
    } else if (ts is String) {
      ms = int.tryParse(ts) ?? 0;
    }
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateFormat('dd MMM yyyy, hh:mm a').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _historyFuture,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
            ),
          );
        }

        final logs = snap.data ?? [];
        if (logs.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Icon(Icons.history_toggle_off_rounded,
                    size: 18, color: Colors.grey.shade400),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No stock movement history recorded yet for this item.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.grey.shade500,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final visibleCount = widget.maxItems != null && logs.length > widget.maxItems!
            ? widget.maxItems!
            : logs.length;

        return ListView.separated(
          shrinkWrap: widget.shrinkWrap,
          physics: widget.physics,
          itemCount: visibleCount,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final log = logs[i];
            final typeStr = (log['type'] ?? '').toString().toUpperCase();
            final actionStr = (log['action'] ?? '').toString().toUpperCase();
            final isAdd = typeStr == 'STOCK_IN' || actionStr == 'STOCK_ADDED';
            final qty = log['qty_changed'] ?? log['quantity'] ?? 0;
            final prevQty = log['previous_qty'];
            final newQty = log['new_qty'];
            final user = (log['user_name'] ?? log['user'] ?? 'Staff')
                .toString()
                .trim();
            final reason = (log['reason'] ?? '').toString().trim();
            final location = (log['location'] ?? '').toString().trim();
            final dateStr = _formatDate(log['created_at'] ?? log['timestamp']);

            return Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isAdd ? Colors.green.shade100 : Colors.red.shade100,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: isAdd ? Colors.green.shade50 : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      isAdd
                          ? Icons.arrow_downward_rounded
                          : Icons.arrow_upward_rounded,
                      size: 18,
                      color: isAdd ? Colors.green.shade700 : Colors.red.shade700,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Icon(Icons.person_outline_rounded,
                                      size: 14, color: Colors.blueGrey.shade700),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      user.isNotEmpty ? user : 'Staff',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                        color: Colors.black87,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: isAdd
                                    ? Colors.green.shade50
                                    : Colors.red.shade50,
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: isAdd
                                      ? Colors.green.shade300
                                      : Colors.red.shade300,
                                ),
                              ),
                              child: Text(
                                isAdd ? '+$qty' : '-$qty',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: isAdd
                                      ? Colors.green.shade800
                                      : Colors.red.shade800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (prevQty != null && newQty != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Stock: $prevQty ➔ $newQty',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.blueGrey.shade700,
                            ),
                          ),
                        ],
                        if (reason.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            reason,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (location.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: Colors.indigo.shade50,
                                  borderRadius: BorderRadius.circular(5),
                                  border:
                                      Border.all(color: Colors.indigo.shade100),
                                ),
                                child: Text(
                                  location,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.indigo.shade700,
                                  ),
                                ),
                              ),
                            if (dateStr.isNotEmpty)
                              Text(
                                dateStr,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade500,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Opens a full scrollable bottom sheet displaying the complete Stock IN/OUT
/// history for a specific item.
Future<void> showItemStockHistorySheet(
  BuildContext context, {
  required String itemKey,
  required String itemName,
  String sku = '',
  int? currentQty,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        expand: false,
        builder: (_, scrollController) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.history_rounded,
                            color: Colors.blue.shade700, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              itemName.isNotEmpty ? itemName : 'Item History',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (sku.isNotEmpty) 'SKU: $sku',
                                if (currentQty != null) 'Current Stock: $currentQty',
                              ].join('  •  '),
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: ItemStockHistoryList(
                      itemKey: itemKey,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
