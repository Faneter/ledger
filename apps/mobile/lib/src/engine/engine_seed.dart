part of '../ledger_engine.dart';

const List<Map<String, dynamic>> _seedBudgetPools = <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 'POOL_FIXED',
    'name': '固定刚需池',
    'pool_type': 'FIXED',
    'is_monthly_budget': true,
    'rollover_strategy': 'ACCUMULATE',
    'description': '话费、游戏月卡、固定订阅',
    'keywords': '话费,移动,电信,联通,理发,剪头,小月卡,大月卡,空月祝福,珍珠纪行',
    'sort_order': 10,
  },
  <String, dynamic>{
    'id': 'POOL_DAILY',
    'name': '高频饮食与洗护池',
    'pool_type': 'DAILY',
    'is_monthly_budget': true,
    'rollover_strategy': 'ACCUMULATE',
    'description': '三餐、零食、水饮、日常洗护等高频动态管控池',
    'keywords':
        '饭卡,食堂,华莱士,塔斯汀,牛奶,芬达,可乐,面,面包,水果,甘果子,鱼干,洗衣服,洗衣液,纸巾,抽纸,牙线,牙膏,洗发水',
    'sort_order': 20,
  },
  <String, dynamic>{
    'id': 'POOL_FLEX',
    'name': '月度弹性发展池',
    'pool_type': 'FLEX',
    'is_monthly_budget': true,
    'rollover_strategy': 'ACCUMULATE',
    'description': '服饰、日用百货、单片机电路、软件外设、交通资料',
    'keywords':
        '短袖,裤子,内裤,袜子,床单,被套,鞋子,衣架,挂钩,泡面碗,指甲剪,卷尺,理线器,书架,电池,打气筒,MSP430,MSPM0,开发板,J-Link,示波器,探头,排针,电容,电阻,焊接,域名,Porkbun,阿里云,MOJITEST,鼠标垫,数据线,磁吸镜片,Pico,打印,复印,教材,题库,文具,公交,地铁,单车,打车,JLPT,N2,报名费,护照,港澳通行证,青旅,考点住宿,iPhone,手机,机械硬盘,希捷,固态硬盘,显示器',
    'sort_order': 30,
  },
  <String, dynamic>{
    'id': 'POOL_EMERGENCY',
    'name': '医疗与突发应急池',
    'pool_type': 'EMERGENCY',
    'is_monthly_budget': true,
    'rollover_strategy': 'ACCUMULATE',
    'description': '纯粹看病买药、突发设备抢修',
    'keywords': '维生素,溃疡,医院,门诊,冷冻,碘伏,棉签,药,修车,内外胎,卡槽,维修,发霉替换',
    'sort_order': 40,
  },
];

const List<Map<String, dynamic>> _seedMonthlyBudgets202611 =
    <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 1,
    'year_month': '2026-11',
    'pool_id': 'POOL_FIXED',
    'base_allocation': '204.00',
    'note': null,
  },
  <String, dynamic>{
    'id': 2,
    'year_month': '2026-11',
    'pool_id': 'POOL_DAILY',
    'base_allocation': '650.00',
    'note': null,
  },
  <String, dynamic>{
    'id': 3,
    'year_month': '2026-11',
    'pool_id': 'POOL_FLEX',
    'base_allocation': '450.00',
    'note': null,
  },
  <String, dynamic>{
    'id': 4,
    'year_month': '2026-11',
    'pool_id': 'POOL_EMERGENCY',
    'base_allocation': '196.00',
    'note': null,
  },
];

const List<Map<String, dynamic>> _seedProjectTags = <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 'TAG_MCU_LAB',
    'name': '单片机硬件实验',
    'tag_type': 'SCENE',
    'target_budget': null,
    'is_active': true,
  },
  <String, dynamic>{
    'id': 'TAG_STOCK_EAT',
    'name': '靠存货/刷饭卡度日',
    'tag_type': 'STOCK_CONSUME',
    'target_budget': null,
    'is_active': true,
  },
];

const List<Map<String, dynamic>> _seedRecurringRules = <Map<String, dynamic>>[
  <String, dynamic>{
    'id': 1,
    'title': '每月固定话费(移动8+电信29+联通49)',
    'cron_cycle': 'MONTHLY',
    'trigger_day': 1,
    'amount': '86.00',
    'budget_pool_id': 'POOL_FIXED',
    'is_active': true,
  },
];
