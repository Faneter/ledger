/**
 * 极客大学生个人记账与预算管理系统 - SQLite 数据库建表与种子数据 (Schema v2)
 * 纯 CNY、去分类、单一优惠字段、动态派生月度滚存、精简周期性规则
 */

export const SCHEMA_SQL = `
-- ----------------------------------------------------------------------------
-- 1. 预算池定义表 (budget_pools)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS budget_pools (
    id                  VARCHAR(32) PRIMARY KEY,
    name                VARCHAR(64) NOT NULL,
    pool_type           VARCHAR(24) NOT NULL CHECK (pool_type IN (
                            'FIXED',        -- 固定刚需池
                            'DAILY',        -- 高频生活池
                            'FLEX',         -- 月度弹性发展池
                            'EMERGENCY'     -- 纯粹医疗与突发意外维修池
                        )),
    is_monthly_budget   BOOLEAN NOT NULL DEFAULT 1,
    rollover_strategy   VARCHAR(24) NOT NULL DEFAULT 'ACCUMULATE' CHECK (rollover_strategy IN (
                            'ACCUMULATE',   -- 结余/超支自动滚入下月同池
                            'RESET'         -- 月末清零
                        )),
    description         TEXT,
    keywords            TEXT DEFAULT NULL,
    sort_order          SMALLINT NOT NULL DEFAULT 100
);

-- ----------------------------------------------------------------------------
-- 2. 月度基础预算配置表 (monthly_budgets)
-- 注：rollover_from_prev 由查询时按月链动态派生，不再落库冗余快照
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS monthly_budgets (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    year_month          CHAR(7) NOT NULL,
    pool_id             VARCHAR(32) NOT NULL REFERENCES budget_pools(id),
    base_allocation     NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
    note                TEXT,
    UNIQUE (year_month, pool_id)
);

-- ----------------------------------------------------------------------------
-- 3. 跨期场景标签与专项项目表 (projects_and_tags)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS projects_and_tags (
    id                  VARCHAR(32) PRIMARY KEY,
    name                VARCHAR(64) NOT NULL UNIQUE,
    tag_type            VARCHAR(24) NOT NULL CHECK (tag_type IN (
                            'PROJECT',      -- 专项立项
                            'SCENE',        -- 消费场景标签
                            'STOCK_CONSUME',-- 零元消耗打卡标记
                            'OFFSET'        -- 冲抵/报销抵扣标签
                        )),
    target_budget       NUMERIC(10, 2) DEFAULT NULL,
    start_date          DATE DEFAULT NULL,
    end_date            DATE DEFAULT NULL,
    is_active           BOOLEAN NOT NULL DEFAULT 1,
    created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ----------------------------------------------------------------------------
-- 4. 周期性固定账单规则表 (recurring_rules)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS recurring_rules (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    title               VARCHAR(64) NOT NULL,
    cron_cycle          VARCHAR(16) NOT NULL CHECK (cron_cycle IN ('MONTHLY', 'YEARLY')),
    trigger_day         SMALLINT NOT NULL,
    amount              NUMERIC(10, 2) NOT NULL,
    budget_pool_id      VARCHAR(32) REFERENCES budget_pools(id),
    is_active           BOOLEAN NOT NULL DEFAULT 1
);

-- ----------------------------------------------------------------------------
-- 5. 交易流水主表 - 订单头 (transaction_headers)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transaction_headers (
    id                  VARCHAR(36) PRIMARY KEY,
    tx_date             DATE NOT NULL,
    tx_timestamp        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    tx_type             VARCHAR(24) NOT NULL CHECK (tx_type IN (
                            'EXPENSE',          -- 常规/专项支出
                            'INCOME'            -- 收入
                        )),
    total_gross         NUMERIC(12, 2) NOT NULL,
    discount            NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    total_net           NUMERIC(12, 2) NOT NULL,
    allocation_mode     VARCHAR(20) NOT NULL DEFAULT 'PROPORTIONAL' CHECK (allocation_mode IN (
                            'SINGLE',
                            'PROPORTIONAL',
                            'PRIMARY_ITEM',
                            'MANUAL'
                        )),
    raw_input_text      TEXT,
    merchant_or_note    TEXT,
    recurring_rule_id   INTEGER DEFAULT NULL REFERENCES recurring_rules(id) ON DELETE SET NULL,
    is_deleted          INTEGER NOT NULL DEFAULT 0,
    updated_hlc         VARCHAR(64) DEFAULT NULL,
    created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ----------------------------------------------------------------------------
-- 6. 交易拆分明细子表 - 预算核销行 (transaction_items)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transaction_items (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    header_id           VARCHAR(36) NOT NULL REFERENCES transaction_headers(id) ON DELETE CASCADE,
    item_index          INTEGER NOT NULL DEFAULT 0,
    item_name           VARCHAR(128) NOT NULL,
    budget_pool_id      VARCHAR(32) DEFAULT NULL REFERENCES budget_pools(id),
    project_tag_id      VARCHAR(32) REFERENCES projects_and_tags(id),
    item_gross          NUMERIC(12, 2) NOT NULL,
    allocated_discount  NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
    item_net            NUMERIC(12, 2) NOT NULL,
    is_primary_item     BOOLEAN NOT NULL DEFAULT 0,
    raw_formula_expr    VARCHAR(64) DEFAULT NULL
);

-- ----------------------------------------------------------------------------
-- 7. 分布式同步与冲突处理表
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sync_meta (
    key                 VARCHAR(64) PRIMARY KEY,
    value               TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_oplog (
    hlc                 VARCHAR(64) PRIMARY KEY,
    node_id             VARCHAR(64) NOT NULL,
    entity_type         VARCHAR(32) NOT NULL,
    entity_id           VARCHAR(64) NOT NULL,
    op_type             VARCHAR(16) NOT NULL,
    payload_json        TEXT NOT NULL,
    created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS sync_conflicts (
    id                  VARCHAR(128) PRIMARY KEY,
    conflict_type       VARCHAR(32) NOT NULL,
    entity_id           VARCHAR(64) NOT NULL,
    winner_hlc          VARCHAR(64) NOT NULL,
    loser_hlc           VARCHAR(64) NOT NULL,
    winner_summary      TEXT NOT NULL,
    loser_summary       TEXT NOT NULL,
    loser_payload_json  TEXT NOT NULL,
    status              VARCHAR(16) NOT NULL DEFAULT 'PENDING',
    created_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ----------------------------------------------------------------------------
-- 8. 应用级配置与迁移版本表
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS app_settings (
    key                 VARCHAR(64) PRIMARY KEY,
    value               TEXT NOT NULL,
    updated_hlc         VARCHAR(64) DEFAULT NULL,
    updated_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS schema_migrations (
    version             INTEGER PRIMARY KEY,
    name                VARCHAR(128) NOT NULL,
    applied_at          TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ----------------------------------------------------------------------------
-- 9. 高频查询索引
-- ----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_tx_headers_date ON transaction_headers(tx_date);
CREATE INDEX IF NOT EXISTS idx_tx_headers_recurring_rule ON transaction_headers(recurring_rule_id);
CREATE INDEX IF NOT EXISTS idx_tx_items_header ON transaction_items(header_id);
CREATE INDEX IF NOT EXISTS idx_tx_items_pool ON transaction_items(budget_pool_id);
CREATE INDEX IF NOT EXISTS idx_tx_items_project ON transaction_items(project_tag_id);
`;

export const SEED_SQL = `
-- ----------------------------------------------------------------------------
-- 1. 初始化四大常规月度预算池（附 DSL 自动路由关键词）
-- ----------------------------------------------------------------------------
INSERT OR IGNORE INTO budget_pools (id, name, pool_type, is_monthly_budget, rollover_strategy, description, keywords, sort_order) VALUES
('POOL_FIXED',     '固定刚需池',         'FIXED',     1, 'ACCUMULATE', '话费、游戏月卡、固定订阅', '话费,移动,电信,联通,理发,剪头,小月卡,大月卡,空月祝福,珍珠纪行', 10),
('POOL_DAILY',     '高频饮食与洗护池',   'DAILY',     1, 'ACCUMULATE', '三餐、零食、水饮、日常洗护', '饭卡,食堂,华莱士,塔斯汀,牛奶,芬达,可乐,面,面包,水果,甘果子,鱼干,洗衣服,洗衣液,纸巾,抽纸,牙线,牙膏,洗发水', 20),
('POOL_FLEX',      '月度弹性发展池',     'FLEX',      1, 'ACCUMULATE', '服饰、百货、电子开发、订阅外设、交通资料', '短袖,裤子,内裤,袜子,床单,被套,鞋子,衣架,挂钩,泡面碗,指甲剪,卷尺,理线器,书架,电池,打气筒,MSP430,MSPM0,开发板,J-Link,示波器,探头,排针,电容,电阻,焊接,域名,Porkbun,阿里云,MOJITEST,鼠标垫,数据线,磁吸镜片,Pico,打印,复印,教材,题库,文具,公交,地铁,单车,打车,JLPT,N2,报名费,护照,港澳通行证,青旅,考点住宿,iPhone,手机,机械硬盘,希捷,固态硬盘,显示器', 30),
('POOL_EMERGENCY', '医疗与突发应急池',   'EMERGENCY', 1, 'ACCUMULATE', '看病买药、突发维修', '维生素,溃疡,医院,门诊,冷冻,碘伏,棉签,药,修车,内外胎,卡槽,维修,发霉替换', 40);

-- ----------------------------------------------------------------------------
-- 2. 初始化默认专项/场景标签
-- ----------------------------------------------------------------------------
INSERT OR IGNORE INTO projects_and_tags (id, name, tag_type, target_budget) VALUES
('TAG_MCU_LAB',    '单片机硬件实验',   'SCENE',         NULL),
('TAG_STOCK_EAT',  '靠存货/刷饭卡度日','STOCK_CONSUME', NULL);

-- ----------------------------------------------------------------------------
-- 3. 默认月度预算 2026-11 (4个常规月度池合计 1500.00 元)
-- ----------------------------------------------------------------------------
INSERT OR IGNORE INTO monthly_budgets (year_month, pool_id, base_allocation) VALUES
('2026-11', 'POOL_FIXED',     204.00),
('2026-11', 'POOL_DAILY',     650.00),
('2026-11', 'POOL_FLEX',      450.00),
('2026-11', 'POOL_EMERGENCY', 196.00);

-- ----------------------------------------------------------------------------
-- 4. 默认周期性规则（纯 CNY）
-- ----------------------------------------------------------------------------
INSERT OR IGNORE INTO recurring_rules (id, title, cron_cycle, trigger_day, amount, budget_pool_id, is_active) VALUES
(1, '每月固定话费(移动8+电信29+联通49)', 'MONTHLY', 1, 86.00, 'POOL_FIXED', 1);
`;
