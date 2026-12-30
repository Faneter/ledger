/**
 * 极客大学生个人记账与预算管理系统 - 核心领域模型与类型契约
 * 所有金额字段统一采用 string 表示两位小数精确金额（如 "31.95"），避免 JSON/浮点数序列化精度丢失。
 */

// ============================================================================
// 1. 预算池相关类型定义
// ============================================================================

/**
 * 预算池类型
 * - FIXED: 固定刚需池
 * - DAILY: 高频生活池（日均动态管控）
 * - FLEX: 月度弹性发展池
 * - EMERGENCY: 纯粹医疗与突发意外维修池
 */
export type PoolType = 'FIXED' | 'DAILY' | 'FLEX' | 'EMERGENCY';

/**
 * 月末结余滚存策略
 * - ACCUMULATE: 累加滚入下月同池（结余或超支）
 * - RESET: 月末清零
 */
export type RolloverStrategy = 'ACCUMULATE' | 'RESET';

/**
 * 预算池实体接口 (budget_pools)
 */
export interface BudgetPool {
  id: string;
  name: string;
  pool_type: PoolType;
  is_monthly_budget: boolean;
  rollover_strategy: RolloverStrategy;
  description: string | null;
  keywords?: string | null;
  sort_order: number;
}

/**
 * 月度预算分配配置 (monthly_budgets)
 */
export interface MonthlyBudget {
  id: number;
  year_month: string;
  pool_id: string;
  base_allocation: string;
  note: string | null;
}

/**
 * 月度预算状态分析看板行（rollover_from_prev 为按月链动态派生计算结果）
 */
export interface MonthlyBudgetStatusRow {
  year_month: string;
  pool_id: string;
  pool_name: string;
  pool_type: PoolType;
  base_allocation: string;
  rollover_from_prev: string;
  total_available_budget: string;
  spent_gross: string;
  total_saved_discount: string;
  spent_net: string;
  remaining_budget: string;
}

// ============================================================================
// 3. 跨期场景与专项标签相关类型定义
// ============================================================================

/**
 * 标签类型
 * - PROJECT: 专项立项（跨月追踪、目标总额）
 * - SCENE: 消费场景标签
 * - STOCK_CONSUME: 零元消耗打卡标记（刷存货/饭卡）
 */
export type TagType = 'PROJECT' | 'SCENE' | 'STOCK_CONSUME' | 'OFFSET';

/**
 * 跨期专项立项与场景标签 (projects_and_tags)
 */
export interface ProjectTag {
  id: string;
  name: string;
  tag_type: TagType;
  target_budget: string | null;
  is_active: boolean;
  start_date?: string | null;
  end_date?: string | null;
  created_at?: string;
}

/**
 * 获取本地时区的今日日期字符串 (YYYY-MM-DD)，避免 UTC 偏移导致凌晨差一天
 */
export function getLocalTodayDateStr(now: Date = new Date()): string {
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

/**
 * 获取本地时区的当前年月字符串 (YYYY-MM)
 */
export function getLocalYearMonthStr(now: Date = new Date()): string {
  return getLocalTodayDateStr(now).slice(0, 7);
}

// ============================================================================
// 5. 交易流水与凑单分摊相关类型定义
// ============================================================================

/**
 * 交易类型
 * - EXPENSE: 常规/专项支出
 * - INCOME: 收入（生活费/兼职/奖学金）
 */
export type TransactionType = 'EXPENSE' | 'INCOME';

/**
 * 凑单满减分摊模式
 * - SINGLE: 单品无拆分
 * - PROPORTIONAL: 按原价等比分摊（最后一项尾差兜底）
 * - PRIMARY_ITEM: 主商品独享全部优惠
 * - MANUAL: 手动指定各子项净额
 */
export type AllocationMode =
  | 'SINGLE'
  | 'PROPORTIONAL'
  | 'PRIMARY_ITEM'
  | 'MANUAL';

/**
 * 交易订单头实体接口 (transaction_headers)
 */
export interface TransactionHeader {
  id: string;
  tx_date: string;
  tx_timestamp: string;
  tx_type: TransactionType;
  total_gross: string;
  discount: string;
  total_net: string;
  allocation_mode: AllocationMode;
  raw_input_text: string | null;
  merchant_or_note: string | null;
  recurring_rule_id?: number | null;
  is_deleted?: boolean;
  updated_hlc?: string;
  created_at?: string;
}

/**
 * 交易子明细实体接口 (transaction_items)
 */
export interface TransactionItem {
  id: number;
  header_id: string;
  tx_id?: string;
  item_index?: number;
  item_name: string;
  budget_pool_id: string | null;
  project_tag_id: string | null;
  item_gross: string;
  allocated_discount: string;
  item_net: string;
  is_primary_item: boolean;
  raw_formula_expr: string | null;
}

/**
 * 交易聚合实体（用于创建/更新完整记账单据）
 */
export interface TransactionAggregate {
  header: TransactionHeader;
  items: TransactionItem[];
}

// ============================================================================
// 6. 周期性规则相关类型定义
// ============================================================================

/**
 * 周期频次
 */
export type CronCycle = 'MONTHLY' | 'YEARLY';

/**
 * 周期性账单规则 (recurring_rules)
 */
export interface RecurringRule {
  id: number;
  title: string;
  cron_cycle: CronCycle;
  trigger_day: number;
  amount: string;
  budget_pool_id: string | null;
  is_active: boolean;
}

// ============================================================================
// 7. 分布式同步与冲突处理契约类型定义
// ============================================================================

/**
 * 支持同步的实体类型
 */
export type SyncEntityType =
  | 'TRANSACTION'
  | 'BUDGET'
  | 'BUDGET_POOL'
  | 'MONTHLY_BUDGET'
  | 'PROJECT_TAG'
  | 'RECURRING_RULE';

/**
 * 同步操作类型
 */
export type SyncOpType = 'UPSERT' | 'DELETE';

/**
 * 操作变更日志条目（基于混合逻辑时钟 HLC）
 */
export interface SyncOpLogEntry<T = unknown> {
  hlc: string;
  node_id: string;
  entity_type: SyncEntityType;
  entity_id: string;
  op_type: SyncOpType;
  payload_json: string;
  created_at: string;
}

/**
 * 冲突类型定义
 * - CONCURRENT_TX_EDIT: 并发编辑同一笔交易流水
 */
export type ConflictType = 'CONCURRENT_TX_EDIT';

/**
 * 冲突解决状态
 */
export type ConflictStatus = 'PENDING' | 'RESOLVED';

/**
 * 分布式冲突记录实体
 */
export interface SyncConflict {
  id: string;
  conflict_type: ConflictType;
  entity_id: string;
  winner_hlc: string;
  loser_hlc: string;
  winner_summary: string;
  loser_summary: string;
  loser_payload_json: string;
  status: ConflictStatus;
  created_at: string;
}

/**
 * 全量数据同步快照包
 */
export interface FullSyncBundle {
  nodeId: string;
  exportedAt: string;
  oplogs: SyncOpLogEntry[];
  monthlyBudgets: MonthlyBudget[];
  budgetPools?: BudgetPool[];
  projectTags?: ProjectTag[];
  recurringRules?: RecurringRule[];
  transactions?: TransactionAggregate[];
  settings?: Record<string, string>;
}

// ============================================================================
// 8. 辅助计算业务模型类型
// ============================================================================

/**
 * 凑单分摊计算输入行
 */
export interface SplitItemInput {
  name: string;
  gross: string;
  budget_pool_id?: string | null;
  project_tag_id?: string | null;
  is_primary?: boolean;
}

/**
 * 凑单分摊计算结果行
 */
export interface SplitItemResult extends SplitItemInput {
  allocated_discount: string;
  net: string;
}
