import {
  ProjectTag,
  BudgetPool,
  TransactionType,
  AllocationMode,
} from './types.js';
import { invokeRustCore } from './wasm-bridge.js';

// ============================================================================
// 1. 默认种子字典常量定义
// ============================================================================

export const DEFAULT_BUDGET_POOLS: BudgetPool[] = [
  {
    id: 'POOL_FIXED',
    name: '固定',
    pool_type: 'FIXED',
    is_monthly_budget: true,
    rollover_strategy: 'ACCUMULATE',
    description: '房租、话费、游戏月卡、定期订阅',
    keywords: '话费,移动,电信,联通,理发,剪头,小月卡,大月卡,空月祝福,珍珠纪行',
    sort_order: 10,
  },
  {
    id: 'POOL_DAILY',
    name: '日常',
    pool_type: 'DAILY',
    is_monthly_budget: true,
    rollover_strategy: 'ACCUMULATE',
    description: '三餐、零食、水饮、日常洗护等高频动态管控池',
    keywords:
      '饭卡,食堂,华莱士,塔斯汀,牛奶,芬达,可乐,面,面包,水果,甘果子,鱼干,洗衣服,洗衣液,纸巾,抽纸,牙线,牙膏,洗发水',
    sort_order: 20,
  },
  {
    id: 'POOL_FLEX',
    name: '弹性',
    pool_type: 'FLEX',
    is_monthly_budget: true,
    rollover_strategy: 'ACCUMULATE',
    description: '服饰、日用百货、单片机电路、软件外设、交通资料',
    keywords:
      '短袖,裤子,内裤,袜子,床单,被套,鞋子,衣架,挂钩,泡面碗,指甲剪,卷尺,理线器,书架,电池,打气筒,MSP430,MSPM0,开发板,J-Link,示波器,探头,排针,电容,电阻,焊接,域名,Porkbun,阿里云,MOJITEST,鼠标垫,数据线,磁吸镜片,Pico,打印,复印,教材,题库,文具,公交,地铁,单车,打车,JLPT,N2,报名费,护照,港澳通行证,青旅,考点住宿,iPhone,手机,机械硬盘,希捷,固态硬盘,显示器',
    sort_order: 30,
  },
  {
    id: 'POOL_EMERGENCY',
    name: '医疗与突发',
    pool_type: 'EMERGENCY',
    is_monthly_budget: true,
    rollover_strategy: 'ACCUMULATE',
    description: '纯粹看病买药、突发设备抢修',
    keywords: '维生素,溃疡,医院,门诊,冷冻,碘伏,棉签,药,修车,内外胎,卡槽,维修,发霉替换',
    sort_order: 40,
  },
];

export const DEFAULT_PROJECT_TAGS: ProjectTag[] = [
  {
    id: 'TAG_MCU_LAB',
    name: '单片机硬件实验',
    tag_type: 'SCENE',
    target_budget: null,
    is_active: true,
  },
  {
    id: 'TAG_STOCK_EAT',
    name: '靠存货/刷饭卡度日',
    tag_type: 'STOCK_CONSUME',
    target_budget: null,
    is_active: true,
  },
];

// ============================================================================
// 2. 算术表达式求值
// ============================================================================

export function evaluateMathFormula(expr: string): {
  gross: string;
  discount: string;
  net: string;
} {
  return invokeRustCore({ op: 'evaluate_math_formula', expr });
}

// ============================================================================
// 3. 解析结果结构与上下文接口定义
// ============================================================================

export interface ParsedDslItemResult {
  item_name: string;
  budget_pool_id: string;
  project_tag_id: string | null;
  item_gross: string;
  allocated_discount: string;
  item_net: string;
  is_primary_item: boolean;
  raw_formula_expr: string | null;
}

export interface ParsedDslResult {
  tx_type: TransactionType;
  total_gross: string;
  discount: string;
  total_net: string;
  allocation_mode: AllocationMode;
  items: ParsedDslItemResult[];
  raw_input_text: string;
  merchant_or_note: string;
}

export interface DslParserContext {
  projectTags?: ProjectTag[];
  budgetPools?: BudgetPool[];
  txDate?: string;
}

/**
 * 极速公式与自然语言解析器（Quick-Parse Input DSL Compiler）
 * 委托 Rust WASM 内核执行
 */
export function parseQuickInputDsl(
  rawText: string,
  context?: DslParserContext
): ParsedDslResult {
  return invokeRustCore<ParsedDslResult>({
    op: 'parse_quick_input_dsl',
    rawText,
    context: context ?? null,
  });
}
