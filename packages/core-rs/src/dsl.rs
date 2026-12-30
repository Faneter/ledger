use alloc::collections::BTreeMap;
use alloc::format;
use alloc::string::{String, ToString};
use alloc::vec::Vec;

use crate::allocation::{SplitItemInput, allocate_split_discounts};
use crate::decimal::{Dec, format_cny, round_cny};
use crate::json::JsonVal;

#[derive(Clone, Debug)]
pub struct ProjectTagDef {
    pub id: String,
    pub name: String,
    pub tag_type: String,
    pub target_budget: Option<String>,
    pub is_active: bool,
}

#[derive(Clone, Debug)]
pub struct BudgetPoolDef {
    pub id: String,
    pub name: String,
    pub pool_type: String,
    pub is_monthly_budget: bool,
    pub rollover_strategy: String,
    pub keywords: Option<String>,
}

pub fn default_budget_pools() -> Vec<BudgetPoolDef> {
    let rows: &[(&str, &str, &str, &str)] = &[
        (
            "POOL_FIXED",
            "固定",
            "FIXED",
            "话费,移动,电信,联通,理发,剪头,小月卡,大月卡,空月祝福,珍珠纪行",
        ),
        (
            "POOL_DAILY",
            "日常",
            "DAILY",
            "饭卡,食堂,华莱士,塔斯汀,牛奶,芬达,可乐,面,面包,水果,甘果子,鱼干,洗衣服,洗衣液,纸巾,抽纸,牙线,牙膏,洗发水",
        ),
        (
            "POOL_FLEX",
            "弹性",
            "FLEX",
            "短袖,裤子,内裤,袜子,床单,被套,鞋子,衣架,挂钩,泡面碗,指甲剪,卷尺,理线器,书架,电池,打气筒,MSP430,MSPM0,开发板,J-Link,示波器,探头,排针,电容,电阻,焊接,域名,Porkbun,阿里云,MOJITEST,鼠标垫,数据线,磁吸镜片,Pico,打印,复印,教材,题库,文具,公交,地铁,单车,打车,JLPT,N2,报名费,护照,港澳通行证,青旅,考点住宿,iPhone,手机,机械硬盘,希捷,固态硬盘,显示器",
        ),
        (
            "POOL_EMERGENCY",
            "医疗与突发",
            "EMERGENCY",
            "维生素,溃疡,医院,门诊,冷冻,碘伏,棉签,药,修车,内外胎,卡槽,维修,发霉替换",
        ),
    ];
    rows.iter()
        .map(|&(id, name, pt, kw)| BudgetPoolDef {
            id: id.to_string(),
            name: name.to_string(),
            pool_type: pt.to_string(),
            is_monthly_budget: true,
            rollover_strategy: String::from("ACCUMULATE"),
            keywords: Some(kw.to_string()),
        })
        .collect()
}

pub fn default_project_tags() -> Vec<ProjectTagDef> {
    let rows: &[(&str, &str, &str, Option<&str>)] = &[
        ("TAG_JLPT_N2", "JLPT_N2考试专项", "PROJECT", Some("800.00")),
        ("TAG_MCU_LAB", "单片机硬件实验", "SCENE", None),
        ("TAG_STOCK_EAT", "靠存货/刷饭卡度日", "STOCK_CONSUME", None),
    ];
    rows.iter()
        .map(|&(id, name, tt, tb)| ProjectTagDef {
            id: id.to_string(),
            name: name.to_string(),
            tag_type: tt.to_string(),
            target_budget: tb.map(ToString::to_string),
            is_active: true,
        })
        .collect()
}

fn pool_alias(key: &str) -> Option<&'static str> {
    match key {
        "日常" | "饮食" | "餐饮" | "吃喝" | "零食" | "水饮" | "洗护" | "日化" | "消耗"
        | "餐饮零食与水饮" | "日常洗护与消耗" => Some("POOL_DAILY"),
        "固定" | "通信" | "话费" | "理发" | "游戏" | "月卡"
        | "通信话费与理发" | "游戏固定大小月卡" => Some("POOL_FIXED"),
        "弹性" | "服饰" | "衣服" | "鞋帽" | "床品" | "日用" | "百货" | "宿舍日用"
        | "电子" | "电路" | "开发" | "单片机" | "数字服务" | "软件订阅" | "订阅" | "外设"
        | "学习" | "打印" | "资料" | "学习资料" | "交通" | "出行" | "考证" | "报名" | "差旅"
        | "大件" | "数码大件"
        | "服饰鞋帽与床品" | "宿舍日用百货" | "电子电路与开发" | "软件订阅与外设"
        | "打印与学习资料" | "日常市内交通" | "考证报名与差旅" | "数码大件购置" => Some("POOL_FLEX"),
        "医疗" | "应急" | "突发" | "买药" | "保健" | "维修" | "修理"
        | "医疗买药与保健" | "突发损坏与维修" => Some("POOL_EMERGENCY"),
        _ => None,
    }
}

fn project_tag_alias(key: &str) -> Option<&'static str> {
    match key {
        "jlpt_n2考试" | "jlpt_n2" | "jlpt" | "n2" | "n2考试" => Some("TAG_JLPT_N2"),
        "mcu" | "单片机" | "硬件实验" | "单片机硬件实验" => Some("TAG_MCU_LAB"),
        "存货" | "刷饭卡" | "靠存货" | "靠存货/刷饭卡度日" => Some("TAG_STOCK_EAT"),
        _ => None,
    }
}

// ============================================================================
// Arithmetic formula evaluator
// ============================================================================

#[derive(Clone, Debug)]
enum MathToken {
    Num(Dec, String),
    Plus,
    Minus,
    Star,
    Slash,
    LParen,
    RParen,
}

impl MathToken {
    fn raw(&self) -> &str {
        match self {
            MathToken::Num(_, s) => s.as_str(),
            MathToken::Plus => "+",
            MathToken::Minus => "-",
            MathToken::Star => "*",
            MathToken::Slash => "/",
            MathToken::LParen => "(",
            MathToken::RParen => ")",
        }
    }
}

fn tokenize_math_expr(expr: &str) -> Result<Vec<MathToken>, String> {
    let mut tokens = Vec::new();
    let mut chars = expr.trim().char_indices().peekable();
    while let Some(&(idx, ch)) = chars.peek() {
        if ch.is_whitespace() {
            chars.next();
            continue;
        }
        match ch {
            '+' => {
                tokens.push(MathToken::Plus);
                chars.next();
            }
            '-' => {
                tokens.push(MathToken::Minus);
                chars.next();
            }
            '*' => {
                tokens.push(MathToken::Star);
                chars.next();
            }
            '/' => {
                tokens.push(MathToken::Slash);
                chars.next();
            }
            '(' => {
                tokens.push(MathToken::LParen);
                chars.next();
            }
            ')' => {
                tokens.push(MathToken::RParen);
                chars.next();
            }
            '0'..='9' | '.' => {
                let start = idx;
                let mut end = idx;
                while let Some(&(j, c2)) = chars.peek() {
                    if c2.is_ascii_digit() || c2 == '.' {
                        end = j + c2.len_utf8();
                        chars.next();
                    } else {
                        break;
                    }
                }
                let raw = &expr.trim()[start..end];
                let val = Dec::parse(raw)?;
                tokens.push(MathToken::Num(val, raw.to_string()));
            }
            other => {
                return Err(format!(
                    "Unexpected character '{}' in arithmetic expression",
                    other
                ));
            }
        }
    }
    Ok(tokens)
}

struct MathParser<'a> {
    tokens: &'a [MathToken],
    pos: usize,
}

impl<'a> MathParser<'a> {
    fn peek(&self) -> Option<&MathToken> {
        self.tokens.get(self.pos)
    }

    fn next(&mut self) -> Result<&MathToken, String> {
        let t = self
            .tokens
            .get(self.pos)
            .ok_or_else(|| String::from("Unexpected end of arithmetic expression"))?;
        self.pos += 1;
        Ok(t)
    }

    fn parse(&mut self) -> Result<Dec, String> {
        if self.tokens.is_empty() {
            return Ok(Dec::ZERO);
        }
        let res = self.parse_additive()?;
        if self.pos < self.tokens.len() {
            return Err(format!("Unexpected token '{}'", self.tokens[self.pos].raw()));
        }
        Ok(res)
    }

    fn parse_additive(&mut self) -> Result<Dec, String> {
        let mut left = self.parse_multiplicative()?;
        while matches!(self.peek(), Some(MathToken::Plus) | Some(MathToken::Minus)) {
            let is_plus = matches!(self.next()?, MathToken::Plus);
            let right = self.parse_multiplicative()?;
            left = if is_plus {
                left.add(right)
            } else {
                left.sub(right)
            };
        }
        Ok(left)
    }

    fn parse_multiplicative(&mut self) -> Result<Dec, String> {
        let mut left = self.parse_primary()?;
        while matches!(self.peek(), Some(MathToken::Star) | Some(MathToken::Slash)) {
            let is_star = matches!(self.next()?, MathToken::Star);
            let right = self.parse_primary()?;
            left = if is_star {
                left.mul(right)
            } else {
                left.checked_div(right)?
            };
        }
        Ok(left)
    }

    fn parse_primary(&mut self) -> Result<Dec, String> {
        let tok = self
            .peek()
            .ok_or_else(|| String::from("Unexpected end of expression"))?
            .clone();
        match tok {
            MathToken::Plus => {
                self.pos += 1;
                self.parse_primary()
            }
            MathToken::Minus => {
                self.pos += 1;
                Ok(self.parse_primary()?.neg())
            }
            MathToken::Num(v, _) => {
                self.pos += 1;
                Ok(v)
            }
            MathToken::LParen => {
                self.pos += 1;
                let val = self.parse_additive()?;
                let closing = self.next()?;
                if !matches!(closing, MathToken::RParen) {
                    return Err(String::from("Expected ')'"));
                }
                Ok(val)
            }
            other => Err(format!("Unexpected token '{}'", other.raw())),
        }
    }
}

#[derive(Clone, Debug)]
pub struct EvaluatedFormula {
    pub gross: String,
    pub discount: String,
    pub net: String,
}

impl EvaluatedFormula {
    pub fn to_json(&self) -> JsonVal {
        let mut m = BTreeMap::new();
        m.insert(String::from("gross"), JsonVal::Str(self.gross.clone()));
        m.insert(String::from("discount"), JsonVal::Str(self.discount.clone()));
        m.insert(String::from("net"), JsonVal::Str(self.net.clone()));
        JsonVal::Obj(m)
    }
}

fn eval_math_dec(expr: &str) -> Result<Dec, String> {
    let trimmed = expr.trim();
    if trimmed.is_empty() {
        return Err(String::from("Empty arithmetic expression"));
    }
    let tokens = tokenize_math_expr(trimmed)?;
    if tokens.is_empty() {
        return Err(String::from("Empty arithmetic expression"));
    }
    MathParser {
        tokens: &tokens,
        pos: 0,
    }
    .parse()
}

pub fn evaluate_math_formula(expr: &str) -> Result<EvaluatedFormula, String> {
    let trimmed = expr.trim();
    if trimmed.is_empty() {
        return Err(String::from("Empty arithmetic expression"));
    }
    let tokens = tokenize_math_expr(trimmed)?;
    if tokens.is_empty() {
        return Err(String::from("Empty arithmetic expression"));
    }

    let net_val = MathParser {
        tokens: &tokens,
        pos: 0,
    }
    .parse()?;

    let mut terms: Vec<(char, Vec<MathToken>)> = Vec::new();
    let mut current_sign = '+';
    let mut current_tokens: Vec<MathToken> = Vec::new();
    let mut depth: i32 = 0;
    let mut has_top_level_minus = false;

    for t in &tokens {
        match t {
            MathToken::LParen => {
                depth += 1;
                current_tokens.push(t.clone());
            }
            MathToken::RParen => {
                depth -= 1;
                if depth < 0 {
                    return Err(String::from("Mismatched ')' in expression"));
                }
                current_tokens.push(t.clone());
            }
            MathToken::Plus | MathToken::Minus if depth == 0 => {
                if !current_tokens.is_empty() {
                    terms.push((current_sign, core::mem::take(&mut current_tokens)));
                } else if matches!(t, MathToken::Minus) {
                    current_sign = '-';
                    continue;
                }
                current_sign = if matches!(t, MathToken::Plus) { '+' } else { '-' };
                if matches!(t, MathToken::Minus) {
                    has_top_level_minus = true;
                }
            }
            _ => current_tokens.push(t.clone()),
        }
    }
    if !current_tokens.is_empty() {
        terms.push((current_sign, current_tokens));
    }

    if !has_top_level_minus {
        let net_formatted = format_cny(net_val);
        return Ok(EvaluatedFormula {
            gross: net_formatted.clone(),
            discount: String::from("0.00"),
            net: net_formatted,
        });
    }

    let mut positive_sum = Dec::ZERO;
    let mut negative_sum = Dec::ZERO;
    for (sign, term_tokens) in terms {
        let val = MathParser {
            tokens: &term_tokens,
            pos: 0,
        }
        .parse()?;
        if sign == '+' {
            positive_sum = positive_sum.add(val);
        } else {
            negative_sum = negative_sum.add(val);
        }
    }

    Ok(EvaluatedFormula {
        gross: format_cny(positive_sum),
        discount: format_cny(negative_sum),
        net: format_cny(net_val),
    })
}

// ============================================================================
// DSL helpers
// ============================================================================

fn is_ascii_num_char(b: u8) -> bool {
    b.is_ascii_digit() || b == b'.'
}

fn replace_first_range(s: &str, start: usize, end: usize, rep: &str) -> String {
    let mut out = String::with_capacity(s.len() - (end - start) + rep.len());
    out.push_str(&s[..start]);
    out.push_str(rep);
    out.push_str(&s[end..]);
    out
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum NetOverrideOp {
    Assign, // =
    Add,    // +=
    Sub,    // -=
    Mul,    // *=
    Div,    // /=
}

#[derive(Clone, Copy, Debug)]
struct NetOverrideSpec {
    op: NetOverrideOp,
    rhs: Dec,
}

fn is_math_primary_start(b: u8) -> bool {
    b.is_ascii_digit() || matches!(b, b'.' | b'(' | b'+' | b'-')
}

fn scan_math_expr_prefix(s: &str) -> Option<usize> {
    let bytes = s.as_bytes();
    if bytes.is_empty() || !is_math_primary_start(bytes[0]) {
        return None;
    }

    let mut pos = 0usize;
    let mut last_end = 0usize;
    let mut expect_operand = true;

    while pos < bytes.len() {
        let mut ws = pos;
        while ws < bytes.len() && bytes[ws].is_ascii_whitespace() {
            ws += 1;
        }
        if ws >= bytes.len() {
            break;
        }

        let b = bytes[ws];
        if expect_operand {
            if matches!(b, b'(' | b'+' | b'-') {
                pos = ws + 1;
                last_end = pos;
            } else if is_ascii_num_char(b) {
                let mut end = ws;
                while end < bytes.len() && is_ascii_num_char(bytes[end]) {
                    end += 1;
                }
                pos = end;
                last_end = pos;
                expect_operand = false;
            } else {
                break;
            }
        } else if b == b')' {
            pos = ws + 1;
            last_end = pos;
        } else if is_formula_op(b) {
            let mut after = ws + 1;
            while after < bytes.len() && bytes[after].is_ascii_whitespace() {
                after += 1;
            }
            if after >= bytes.len() || is_math_primary_start(bytes[after]) {
                pos = ws + 1;
                last_end = pos;
                expect_operand = true;
            } else {
                break;
            }
        } else {
            break;
        }
    }

    if last_end > 0 { Some(last_end) } else { None }
}

fn extract_eq_override(s: &str) -> Option<(usize, usize, NetOverrideOp, String)> {
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'=' {
            let (op_start, op) = if i > 0 {
                match bytes[i - 1] {
                    b'+' => (i - 1, NetOverrideOp::Add),
                    b'-' => (i - 1, NetOverrideOp::Sub),
                    b'*' => (i - 1, NetOverrideOp::Mul),
                    b'/' => (i - 1, NetOverrideOp::Div),
                    _ => (i, NetOverrideOp::Assign),
                }
            } else {
                (i, NetOverrideOp::Assign)
            };

            let mut j = i + 1;
            while j < bytes.len() && bytes[j].is_ascii_whitespace() {
                j += 1;
            }
            if let Some(len) = scan_math_expr_prefix(&s[j..]) {
                return Some((op_start, j + len, op, s[j..j + len].to_string()));
            }
        }
        i += 1;
    }
    None
}

fn strip_at_tokens(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.char_indices().peekable();
    while let Some(&(_, ch)) = chars.peek() {
        if ch == '@' {
            chars.next();
            let mut count = 0;
            while let Some(&(_, c2)) = chars.peek() {
                if !c2.is_whitespace() && c2 != '+' && c2 != '#' && c2 != '=' {
                    count += 1;
                    chars.next();
                } else {
                    break;
                }
            }
            if count > 0 {
                out.push(' ');
            } else {
                out.push('@');
            }
        } else {
            out.push(ch);
            chars.next();
        }
    }
    out.trim().to_string()
}

fn split_sub_items(working: &str) -> Vec<String> {
    // Matches JS `.split(/\s*\+\s*(?=[\p{L}\p{Script=Han}])/u).map(s => s.trim()).filter(Boolean)`
    let mut parts = Vec::new();
    let mut seg_start = 0;
    let bytes = working.as_bytes();
    let mut i = 0;

    while i < bytes.len() {
        let ch = working[i..].chars().next().unwrap();
        if ch.is_whitespace() {
            let ws_start = i;
            let mut j = i + ch.len_utf8();
            while j < bytes.len() {
                let c2 = working[j..].chars().next().unwrap();
                if c2.is_whitespace() {
                    j += c2.len_utf8();
                } else {
                    break;
                }
            }
            if j < bytes.len() && bytes[j] == b'+' {
                let mut k = j + 1;
                while k < bytes.len() {
                    let c3 = working[k..].chars().next().unwrap();
                    if c3.is_whitespace() {
                        k += c3.len_utf8();
                    } else {
                        break;
                    }
                }
                if let Some(next_ch) = working[k..].chars().next() {
                    if next_ch.is_alphabetic() {
                        let piece = working[seg_start..ws_start].trim();
                        if !piece.is_empty() {
                            parts.push(piece.to_string());
                        }
                        seg_start = k;
                        i = k;
                        continue;
                    }
                }
            }
            i = j;
        } else if ch == '+' {
            let plus_pos = i;
            let mut k = i + 1;
            while k < bytes.len() {
                let c3 = working[k..].chars().next().unwrap();
                if c3.is_whitespace() {
                    k += c3.len_utf8();
                } else {
                    break;
                }
            }
            if let Some(next_ch) = working[k..].chars().next() {
                if next_ch.is_alphabetic() {
                    let piece = working[seg_start..plus_pos].trim();
                    if !piece.is_empty() {
                        parts.push(piece.to_string());
                    }
                    seg_start = k;
                    i = k;
                    continue;
                }
            }
            i += 1;
        } else {
            i += ch.len_utf8();
        }
    }
    let last = working[seg_start..].trim();
    if !last.is_empty() {
        parts.push(last.to_string());
    }
    parts
}

fn extract_hash_tags(item_str: &str) -> (Vec<String>, String) {
    let mut tags = Vec::new();
    let mut cleaned = String::with_capacity(item_str.len());
    let mut chars = item_str.char_indices().peekable();
    while let Some(&(_, ch)) = chars.peek() {
        if ch == '#' {
            chars.next();
            let mut tag = String::new();
            while let Some(&(_, c2)) = chars.peek() {
                if !c2.is_whitespace() && c2 != '#' && c2 != '=' {
                    tag.push(c2);
                    chars.next();
                } else {
                    break;
                }
            }
            if !tag.is_empty() {
                tags.push(tag);
                cleaned.push(' ');
            } else {
                cleaned.push('#');
            }
        } else {
            cleaned.push(ch);
            chars.next();
        }
    }
    (tags, cleaned.trim().to_string())
}

fn is_formula_core_char(b: u8) -> bool {
    b.is_ascii_digit() || matches!(b, b'.' | b'+' | b'-' | b'*' | b'/' | b'(' | b')')
}

fn is_formula_op(b: u8) -> bool {
    matches!(b, b'+' | b'-' | b'*' | b'/')
}

fn matches_formula_expr_whole(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.is_empty() {
        return false;
    }
    let mut i = 0;
    if !is_formula_core_char(bytes[i]) {
        return false;
    }
    while i < bytes.len() && is_formula_core_char(bytes[i]) {
        i += 1;
    }
    while i < bytes.len() {
        let mut j = i;
        while j < bytes.len() && bytes[j].is_ascii_whitespace() {
            j += 1;
        }
        if j >= bytes.len() || !is_formula_op(bytes[j]) {
            return false;
        }
        j += 1;
        while j < bytes.len() && bytes[j].is_ascii_whitespace() {
            j += 1;
        }
        if j >= bytes.len() || !is_formula_core_char(bytes[j]) {
            return false;
        }
        while j < bytes.len() && is_formula_core_char(bytes[j]) {
            j += 1;
        }
        i = j;
    }
    true
}

fn split_item_name_and_formula(item_str: &str) -> Result<(String, String), String> {
    for (idx, _) in item_str.char_indices() {
        let tail = &item_str[idx..];
        if !tail.starts_with(|c: char| c.is_whitespace()) && matches_formula_expr_whole(tail) {
            let prefix = item_str[..idx].trim();
            let name = if prefix.is_empty() {
                String::from("商品支出")
            } else {
                prefix.to_string()
            };
            return Ok((name, tail.trim().to_string()));
        }
    }
    // Fallback trailing number
    let bytes = item_str.as_bytes();
    let mut end = bytes.len();
    if end > 0 && is_ascii_num_char(bytes[end - 1]) {
        let mut start = end - 1;
        while start > 0 && is_ascii_num_char(bytes[start - 1]) {
            start -= 1;
        }
        let prefix = item_str[..start].trim();
        let name = if prefix.is_empty() {
            String::from("商品支出")
        } else {
            prefix.to_string()
        };
        return Ok((name, item_str[start..end].to_string()));
    }
    let _ = &mut end;
    Err(format!("Unable to extract formula from \"{}\"", item_str))
}

struct TagResolution<'a> {
    project_tag: Option<&'a ProjectTagDef>,
    budget_pool: Option<&'a BudgetPoolDef>,
}

fn fallback_pool_id(pools: &[BudgetPoolDef]) -> String {
    if let Some(p) = pools.iter().find(|p| p.id == "POOL_DAILY") {
        return p.id.clone();
    }
    if let Some(p) = pools.first() {
        return p.id.clone();
    }
    String::from("POOL_DAILY")
}

fn resolve_tag_or_pool<'a>(
    raw_tag: &str,
    project_tags: &'a [ProjectTagDef],
    budget_pools: &'a [BudgetPoolDef],
) -> TagResolution<'a> {
    let clean = raw_tag.strip_prefix('#').unwrap_or(raw_tag).trim();
    let lower = clean.to_lowercase();

    // A. Project tags
    if let Some(alias_id) = project_tag_alias(&lower).or_else(|| project_tag_alias(clean)) {
        if let Some(pt) = project_tags.iter().find(|p| p.id == alias_id) {
            return TagResolution {
                project_tag: Some(pt),
                budget_pool: None,
            };
        }
    }
    if let Some(pt) = project_tags.iter().find(|p| p.id.to_lowercase() == lower) {
        return TagResolution {
            project_tag: Some(pt),
            budget_pool: None,
        };
    }
    if let Some(pt) = project_tags.iter().find(|p| p.name.to_lowercase() == lower) {
        return TagResolution {
            project_tag: Some(pt),
            budget_pool: None,
        };
    }
    if let Some(pt) = project_tags.iter().find(|p| {
        let nl = p.name.to_lowercase();
        nl.contains(&lower) || lower.contains(&nl)
    }) {
        return TagResolution {
            project_tag: Some(pt),
            budget_pool: None,
        };
    }

    // B. Budget pools (exact id/name, alias, substring, keywords)
    if let Some(bp) = budget_pools.iter().find(|p| p.id.to_lowercase() == lower) {
        return TagResolution {
            project_tag: None,
            budget_pool: Some(bp),
        };
    }
    if let Some(bp) = budget_pools.iter().find(|p| p.name.to_lowercase() == lower) {
        return TagResolution {
            project_tag: None,
            budget_pool: Some(bp),
        };
    }
    if let Some(alias_id) = pool_alias(&lower).or_else(|| pool_alias(clean)) {
        if let Some(bp) = budget_pools.iter().find(|p| p.id == alias_id) {
            return TagResolution {
                project_tag: None,
                budget_pool: Some(bp),
            };
        }
    }
    if let Some(bp) = budget_pools.iter().find(|p| {
        let nl = p.name.to_lowercase();
        nl.contains(&lower) || lower.contains(&nl)
    }) {
        return TagResolution {
            project_tag: None,
            budget_pool: Some(bp),
        };
    }
    if let Some(bp) = budget_pools.iter().find(|p| {
        p.keywords.as_deref().is_some_and(|kws| {
            kws.split(',')
                .map(|k| k.trim().to_lowercase())
                .filter(|k| !k.is_empty())
                .any(|kw| kw == lower || lower.contains(&kw))
        })
    }) {
        return TagResolution {
            project_tag: None,
            budget_pool: Some(bp),
        };
    }

    TagResolution {
        project_tag: None,
        budget_pool: None,
    }
}

fn auto_match_pool_by_item_name<'a>(
    item_name: &str,
    budget_pools: &'a [BudgetPoolDef],
) -> Option<&'a BudgetPoolDef> {
    let name_lower = item_name.to_lowercase();
    let mut best_match: Option<&'a BudgetPoolDef> = None;
    let mut max_kw_len = 0usize;

    for pool in budget_pools {
        if let Some(ref kws) = pool.keywords {
            for kw in kws.split(',').map(str::trim) {
                if !kw.is_empty() && name_lower.contains(&kw.to_lowercase()) {
                    if kw.chars().count() > max_kw_len {
                        max_kw_len = kw.chars().count();
                        best_match = Some(pool);
                    }
                }
            }
        }
    }
    best_match
}

struct IntermediateItem {
    name: String,
    raw_formula: Option<String>,
    gross: String,
    discount: String,
    net: String,
    pool_id: Option<String>,
    project_tag_id: Option<String>,
    is_primary: bool,
}

fn parsed_item_json(
    item_name: String,
    budget_pool_id: String,
    project_tag_id: Option<String>,
    item_gross: String,
    allocated_discount: String,
    item_net: String,
    is_primary_item: bool,
    raw_formula_expr: Option<String>,
) -> JsonVal {
    let mut m = BTreeMap::new();
    m.insert(String::from("item_name"), JsonVal::Str(item_name));
    m.insert(String::from("budget_pool_id"), JsonVal::Str(budget_pool_id));
    m.insert(
        String::from("project_tag_id"),
        match project_tag_id {
            Some(s) => JsonVal::Str(s),
            None => JsonVal::Null,
        },
    );
    m.insert(String::from("item_gross"), JsonVal::Str(item_gross));
    m.insert(
        String::from("allocated_discount"),
        JsonVal::Str(allocated_discount),
    );
    m.insert(String::from("item_net"), JsonVal::Str(item_net));
    m.insert(String::from("is_primary_item"), JsonVal::Bool(is_primary_item));
    m.insert(
        String::from("raw_formula_expr"),
        match raw_formula_expr {
            Some(s) => JsonVal::Str(s),
            None => JsonVal::Null,
        },
    );
    JsonVal::Obj(m)
}

pub fn parse_quick_input_dsl(
    raw_text: &str,
    project_tags: Option<&[ProjectTagDef]>,
    budget_pools: Option<&[BudgetPoolDef]>,
) -> Result<JsonVal, String> {
    let trimmed_text = raw_text.trim();
    if trimmed_text.is_empty() {
        return Err(String::from("Empty DSL input text"));
    }

    let def_pools;
    let pools = match budget_pools {
        Some(p) if !p.is_empty() => p,
        _ => {
            def_pools = default_budget_pools();
            &def_pools
        }
    };
    let def_tags;
    let tags = match project_tags {
        Some(t) => t,
        None => {
            def_tags = default_project_tags();
            &def_tags
        }
    };

    let mut working = trimmed_text.to_string();

    // A. `= expr`, `+= expr`, `-= expr`, `*= expr`, `/= expr` net override
    let mut merged_net_override: Option<NetOverrideSpec> = None;
    if let Some((start, end, op, expr_str)) = extract_eq_override(&working) {
        let rhs = eval_math_dec(&expr_str)?;
        merged_net_override = Some(NetOverrideSpec { op, rhs });
        working = replace_first_range(&working, start, end, " ");
    }

    // B. Strip legacy `@xxx` account markers
    working = strip_at_tokens(&working);

    // C. Split sub-items
    let mut global_pool_id: Option<String> = None;
    let mut global_project_tag_id: Option<String> = None;

    let raw_sub_items = split_sub_items(&working);
    if raw_sub_items.is_empty() {
        return Err(format!(
            "Unable to extract transaction items from: \"{}\"",
            raw_text
        ));
    }

    let mut parsed_items: Vec<IntermediateItem> = Vec::with_capacity(raw_sub_items.len());

    for (idx, raw_item) in raw_sub_items.iter().enumerate() {
        let mut item_str = raw_item.as_str().to_string();
        let mut item_pool_id: Option<String> = None;
        let mut item_project_tag_id: Option<String> = None;
        let mut is_primary = false;

        if let Some(rest) = item_str.strip_prefix('*').or_else(|| item_str.strip_prefix('!')) {
            is_primary = true;
            item_str = rest.trim().to_string();
        }

        let (item_tags, cleaned_item_str) = extract_hash_tags(&item_str);
        item_str = cleaned_item_str;

        for tag_tok in item_tags {
            let resolved = resolve_tag_or_pool(&tag_tok, tags, pools);
            if let Some(pt) = resolved.project_tag {
                item_project_tag_id = Some(pt.id.clone());
                if item_pool_id.is_none() && pt.tag_type == "PROJECT" {
                    item_pool_id = pools
                        .iter()
                        .find(|p| p.id == "POOL_FLEX")
                        .map(|p| p.id.clone());
                }
            }
            if let Some(bp) = resolved.budget_pool {
                item_pool_id = Some(bp.id.clone());
            }
        }

        if idx == raw_sub_items.len() - 1 {
            if let Some(ref p) = item_pool_id {
                global_pool_id = Some(p.clone());
            }
            if let Some(ref t) = item_project_tag_id {
                global_project_tag_id = Some(t.clone());
            }
        }

        let (name, formula) = split_item_name_and_formula(&item_str).map_err(|_| {
            format!(
                "Unable to parse price formula for item \"{}\" in: \"{}\"",
                item_str, raw_text
            )
        })?;
        let evaluated = evaluate_math_formula(&formula)?;
        parsed_items.push(IntermediateItem {
            name,
            raw_formula: Some(formula),
            gross: evaluated.gross,
            discount: evaluated.discount,
            net: evaluated.net,
            pool_id: item_pool_id,
            project_tag_id: item_project_tag_id,
            is_primary,
        });
    }

    // Post-pass inheritance and keyword pool routing
    let default_pool = fallback_pool_id(pools);
    for item in &mut parsed_items {
        if item.pool_id.is_none() {
            item.pool_id = global_pool_id.clone();
        }
        if item.project_tag_id.is_none() {
            item.project_tag_id = global_project_tag_id.clone();
        }

        if item.pool_id.is_none() {
            if let Some(ref pt_id) = item.project_tag_id {
                let pt = tags.iter().find(|p| &p.id == pt_id);
                if pt.is_some_and(|p| p.tag_type == "PROJECT") {
                    item.pool_id = pools
                        .iter()
                        .find(|p| p.id == "POOL_FLEX")
                        .map(|p| p.id.clone());
                }
            }
        }

        if item.pool_id.is_none() {
            if let Some(matched) = auto_match_pool_by_item_name(&item.name, pools) {
                item.pool_id = Some(matched.id.clone());
            } else {
                item.pool_id = Some(default_pool.clone());
            }
        }
    }

    // Scenario 2: Split discount / total net override (`=`, `+=`, `-=`, `*=`, `/=`)
    if let Some(override_spec) = merged_net_override {
        let mut total_gross_acc = Dec::ZERO;
        let mut total_item_net_acc = Dec::ZERO;
        for it in &parsed_items {
            total_gross_acc = total_gross_acc.add(Dec::parse(&it.gross)?);
            total_item_net_acc = total_item_net_acc.add(Dec::parse(&it.net)?);
        }
        let total_gross_dec = round_cny(total_gross_acc);
        let total_item_net_dec = round_cny(total_item_net_acc);
        let computed_net_dec = match override_spec.op {
            NetOverrideOp::Assign => override_spec.rhs,
            NetOverrideOp::Add => total_item_net_dec.add(override_spec.rhs),
            NetOverrideOp::Sub => total_item_net_dec.sub(override_spec.rhs),
            NetOverrideOp::Mul => total_item_net_dec.mul(override_spec.rhs),
            NetOverrideOp::Div => total_item_net_dec.checked_div(override_spec.rhs)?,
        };
        let total_net_dec = round_cny(computed_net_dec);
        let total_discount_dec = round_cny(total_gross_dec.sub(total_net_dec));

        let split_inputs: Vec<SplitItemInput> = parsed_items
            .iter()
            .map(|it| SplitItemInput {
                name: it.name.clone(),
                gross: Dec::parse(&it.gross).unwrap_or(Dec::ZERO),
                budget_pool_id: it.pool_id.clone(),
                project_tag_id: it.project_tag_id.clone(),
                is_primary: Some(it.is_primary),
                extra: BTreeMap::new(),
            })
            .collect();

        let has_primary = parsed_items.iter().any(|it| it.is_primary);
        let mode = if has_primary {
            "PRIMARY_ITEM"
        } else {
            "PROPORTIONAL"
        };

        let allocated = allocate_split_discounts(&split_inputs, total_net_dec, mode, None)?;
        let final_items: Vec<JsonVal> = parsed_items
            .iter()
            .zip(allocated.iter())
            .map(|(it, alloc_row)| {
                parsed_item_json(
                    it.name.clone(),
                    it.pool_id.clone().unwrap(),
                    it.project_tag_id.clone(),
                    alloc_row.gross.clone(),
                    alloc_row.allocated_discount.clone(),
                    alloc_row.net.clone(),
                    it.is_primary,
                    it.raw_formula.clone(),
                )
            })
            .collect();

        let note = parsed_items
            .iter()
            .map(|it| it.name.as_str())
            .collect::<Vec<_>>()
            .join(" + ");

        let mut out = BTreeMap::new();
        out.insert(String::from("tx_type"), JsonVal::Str(String::from("EXPENSE")));
        out.insert(
            String::from("total_gross"),
            JsonVal::Str(format_cny(total_gross_dec)),
        );
        out.insert(
            String::from("discount"),
            JsonVal::Str(format_cny(total_discount_dec)),
        );
        out.insert(
            String::from("total_net"),
            JsonVal::Str(format_cny(total_net_dec)),
        );
        out.insert(
            String::from("allocation_mode"),
            JsonVal::Str(mode.to_string()),
        );
        out.insert(String::from("items"), JsonVal::Arr(final_items));
        out.insert(
            String::from("raw_input_text"),
            JsonVal::Str(raw_text.to_string()),
        );
        out.insert(String::from("merchant_or_note"), JsonVal::Str(note));
        return Ok(JsonVal::Obj(out));
    }

    // Scenario 1: Normal / self-contained formula discount
    let mut gross_acc = Dec::ZERO;
    let mut disc_acc = Dec::ZERO;
    for it in &parsed_items {
        gross_acc = gross_acc.add(Dec::parse(&it.gross)?);
        disc_acc = disc_acc.add(Dec::parse(&it.discount)?);
    }
    let total_gross_dec = round_cny(gross_acc);
    let total_item_disc_dec = round_cny(disc_acc);
    let total_net_dec = round_cny(total_gross_dec.sub(total_item_disc_dec));

    let alloc_mode = if parsed_items.len() == 1 {
        "SINGLE"
    } else {
        "MANUAL"
    };
    let is_single = parsed_items.len() == 1;
    let final_items: Vec<JsonVal> = parsed_items
        .iter()
        .map(|it| {
            parsed_item_json(
                it.name.clone(),
                it.pool_id.clone().unwrap(),
                it.project_tag_id.clone(),
                it.gross.clone(),
                it.discount.clone(),
                it.net.clone(),
                if is_single { true } else { it.is_primary },
                it.raw_formula.clone(),
            )
        })
        .collect();

    let note = parsed_items
        .iter()
        .map(|it| it.name.as_str())
        .collect::<Vec<_>>()
        .join(" + ");

    let mut out = BTreeMap::new();
    out.insert(String::from("tx_type"), JsonVal::Str(String::from("EXPENSE")));
    out.insert(
        String::from("total_gross"),
        JsonVal::Str(format_cny(total_gross_dec)),
    );
    out.insert(
        String::from("discount"),
        JsonVal::Str(format_cny(total_item_disc_dec)),
    );
    out.insert(
        String::from("total_net"),
        JsonVal::Str(format_cny(total_net_dec)),
    );
    out.insert(
        String::from("allocation_mode"),
        JsonVal::Str(alloc_mode.to_string()),
    );
    out.insert(String::from("items"), JsonVal::Arr(final_items));
    out.insert(
        String::from("raw_input_text"),
        JsonVal::Str(raw_text.to_string()),
    );
    out.insert(String::from("merchant_or_note"), JsonVal::Str(note));
    Ok(JsonVal::Obj(out))
}
