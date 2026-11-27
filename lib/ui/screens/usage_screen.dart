import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/usage/usage_models.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 用量统计页。
///
/// 只做「看」：今日/本月/全部的 token 与费用、每日趋势、按模型分布、最近明细。
/// 额度设置不在这里，在设置页——统计是结果，限额是策略，混在一起会让人搞不清
/// 改哪个才会真的拦住请求。
class UsageScreen extends StatefulWidget {
  const UsageScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends State<UsageScreen> {
  /// today / month / all
  String _range = 'today';
  bool _loading = true;

  UsageTotals _totals = UsageTotals.empty;
  List<UsageDaily> _series = <UsageDaily>[];
  List<UsageByModel> _byModel = <UsageByModel>[];
  List<UsageRecord> _recent = <UsageRecord>[];

  /// 当前额度周期的用量（和 _range 无关，始终是「现在这个周期」）。
  UsageTotals _quotaUsed = UsageTotals.empty;

  AppState get app => widget.appState;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final usage = app.usage;
    final now = DateTime.now();
    final day = _range == 'today' ? UsageClock.dayKey(now) : null;
    final month = _range == 'month' ? UsageClock.monthKey(now) : null;

    final totals = await usage.totals(day: day, month: month);
    final series = await usage.dailySeries(days: 14);
    final byModel = await usage.byModel(day: day, month: month);
    final recent = await usage.recent(limit: 50);

    UsageTotals quotaUsed = UsageTotals.empty;
    if (app.quota.policy.enabled) {
      try {
        quotaUsed = await app.quota.currentPeriodTotals();
      } catch (_) {
        quotaUsed = UsageTotals.empty;
      }
    }

    if (!mounted) return;
    setState(() {
      _totals = totals;
      _series = series;
      _byModel = byModel;
      _recent = recent;
      _quotaUsed = quotaUsed;
      _loading = false;
    });
  }

  Future<void> _clear() async {
    final ok = await confirmDialog(
      context,
      title: 'usage.clearTitle'.tr(),
      message: 'usage.clearMessage'.tr(),
      confirmLabel: 'common.clear'.tr(),
      destructive: true,
    );
    if (!ok) return;
    await app.usage.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('usage.title'.tr()),
        actions: <Widget>[
          IconButton(
            tooltip: 'common.refresh'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          IconButton(
            tooltip: 'common.clear'.tr(),
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _clear,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: <Widget>[
                _rangeSelector(),
                const SizedBox(height: 16),
                _summaryCards(),
                const SizedBox(height: 20),
                if (app.quota.policy.enabled) ...<Widget>[
                  _quotaCard(),
                  const SizedBox(height: 20),
                ],
                SectionHeader('usage.trend'.tr()),
                _trendChart(),
                const SizedBox(height: 20),
                SectionHeader('usage.byModel'.tr()),
                _modelList(),
                const SizedBox(height: 20),
                SectionHeader('usage.recent'.tr()),
                _recentList(),
                const SizedBox(height: 12),
                Text(
                  'usage.storage'.tr(args: <String>[app.usage.label]),
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                ),
              ],
            ),
    );
  }

  Widget _rangeSelector() {
    final options = <(String, String)>[
      ('today', 'usage.rangeToday'.tr()),
      ('month', 'usage.rangeMonth'.tr()),
      ('all', 'usage.rangeAll'.tr()),
    ];
    return Row(
      children: options.map((option) {
        final selected = _range == option.$1;
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GestureDetector(
            onTap: () {
              if (_range == option.$1) return;
              setState(() => _range = option.$1);
              _load();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: selected
                    ? SoulForgeTheme.ember.withValues(alpha: 0.18)
                    : SoulForgeTheme.coalLight,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected
                      ? SoulForgeTheme.ember.withValues(alpha: 0.6)
                      : Colors.transparent,
                ),
              ),
              child: Text(
                option.$2,
                style: TextStyle(
                  fontSize: 12,
                  color: selected ? SoulForgeTheme.ember : SoulForgeTheme.ash,
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _summaryCards() {
    return Row(
      children: <Widget>[
        Expanded(
          child: _statCard('usage.requests'.tr(), '${_totals.requests}', Icons.bolt_outlined),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _statCard(
            'usage.tokens'.tr(),
            formatTokenCount(_totals.totalTokens),
            Icons.data_usage,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _statCard(
            'usage.cost'.tr(),
            formatCostUsd(_totals.costMicros),
            Icons.payments_outlined,
          ),
        ),
      ],
    );
  }

  Widget _statCard(String label, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: SoulForgeTheme.coalLighter),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 13, color: SoulForgeTheme.ash),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: SoulForgeTheme.emberBright,
            ),
          ),
        ],
      ),
    );
  }

  Widget _quotaCard() {
    final policy = app.quota.policy;
    final limit = policy.globalLimitTokens;
    final used = _quotaUsed.totalTokens;
    final ratio = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
    final periodLabel = policy.isMonthly ? 'quota.periodThisMonth'.tr() : 'quota.periodToday'.tr();
    final overWarn = limit > 0 && used / limit >= policy.warnRatio;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: overWarn
              ? SoulForgeTheme.blood.withValues(alpha: 0.5)
              : SoulForgeTheme.coalLighter,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                overWarn ? Icons.warning_amber_rounded : Icons.speed_outlined,
                size: 15,
                color: overWarn ? SoulForgeTheme.blood : SoulForgeTheme.mint,
              ),
              const SizedBox(width: 6),
              Text(
                'usage.quotaCard'.tr(args: <String>[periodLabel]),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                limit > 0
                    ? '${formatTokenCount(used)} / ${formatTokenCount(limit)}'
                    : '${formatTokenCount(used)} · ${'usage.noLimit'.tr()}',
                style: const TextStyle(fontSize: 11, color: SoulForgeTheme.ash),
              ),
            ],
          ),
          if (limit > 0) ...<Widget>[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                backgroundColor: SoulForgeTheme.coalLighter,
                color: overWarn ? SoulForgeTheme.blood : SoulForgeTheme.mint,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'usage.remaining'.tr(args: <String>[
                formatTokenCount((limit - used).clamp(0, limit)),
              ]) +
                  (policy.modelLimits.isEmpty
                      ? ''
                      : ' · ${'usage.modelLimits'.tr(args: <String>['${policy.modelLimits.length}'])}'),
              style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
            ),
          ],
        ],
      ),
    );
  }

  Widget _trendChart() {
    if (_series.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text(
          'usage.emptyTrend'.tr(),
          style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
        ),
      );
    }

    var maxValue = 0;
    for (final d in _series) {
      if (d.totalTokens > maxValue) maxValue = d.totalTokens;
    }

    return Container(
      height: 130,
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      decoration: BoxDecoration(
        color: SoulForgeTheme.coalLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: SoulForgeTheme.coalLighter),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: _series.map((d) {
          final ratio = maxValue == 0 ? 0.0 : d.totalTokens / maxValue;
          final height = (ratio * 84).clamp(2.0, 84.0);
          return Expanded(
            child: Tooltip(
              message: '${d.day}\n${formatTokenCount(d.totalTokens)} tokens',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    Container(
                      height: height,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: <Color>[
                            SoulForgeTheme.ember.withValues(alpha: 0.55),
                            SoulForgeTheme.emberBright,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      d.day.length >= 10 ? d.day.substring(5) : d.day,
                      style: const TextStyle(
                        fontSize: 8,
                        color: SoulForgeTheme.ash,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _modelList() {
    if (_byModel.isEmpty) {
      return Text(
        'usage.emptyData'.tr(),
        style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
      );
    }
    final maxTokens = _byModel.first.totalTokens;

    return Column(
      children: _byModel.map((m) {
        final ratio = maxTokens == 0 ? 0.0 : m.totalTokens / maxTokens;
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: SoulForgeTheme.coalLight,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      m.model.isEmpty ? 'usage.unknownModel'.tr() : m.model,
                      style: const TextStyle(fontSize: 12),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${formatTokenCount(m.totalTokens)} · '
                    '${'usage.requestsCount'.tr(args: <String>['${m.requests}'])} · '
                    '${formatCostUsd(m.costMicros)}',
                    style: const TextStyle(
                      fontSize: 10,
                      color: SoulForgeTheme.ash,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 3,
                  backgroundColor: SoulForgeTheme.coalLighter,
                  color: SoulForgeTheme.soul,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _recentList() {
    if (_recent.isEmpty) {
      return Text(
        'usage.emptyRecent'.tr(),
        style: const TextStyle(fontSize: 12, color: SoulForgeTheme.ash),
      );
    }
    return Column(
      children: _recent.take(20).map((r) {
        final time = DateTime.fromMillisecondsSinceEpoch(r.ts);
        final hh = time.hour.toString().padLeft(2, '0');
        final mm = time.minute.toString().padLeft(2, '0');
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 44,
                child: Text(
                  '$hh:$mm',
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                ),
              ),
              SizedBox(
                width: 52,
                child: Text(
                  UsageKind.labelKey(r.kind).tr(),
                  style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
                ),
              ),
              Expanded(
                child: Text(
                  r.model,
                  style: const TextStyle(fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '${formatTokenCount(r.totalTokens)} tok',
                style: const TextStyle(fontSize: 10, color: SoulForgeTheme.ash),
              ),
              if (!r.ok) ...<Widget>[
                const SizedBox(width: 4),
                const Icon(Icons.error_outline, size: 11, color: SoulForgeTheme.blood),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }
}
