import type http from 'node:http';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { z } from 'zod';
import {
  getLocalTodayDateStr,
  getLocalYearMonthStr,
  parseQuickInputDsl,
} from '@ledger/core';
import type { LedgerRepository } from '@ledger/db';

export interface McpHandlerOptions {
  getRepo: () => LedgerRepository;
  readOnly?: boolean;
}

function jsonResult(data: unknown) {
  return {
    content: [
      {
        type: 'text' as const,
        text: JSON.stringify(data, null, 2),
      },
    ],
  };
}

function errorResult(err: unknown) {
  return {
    isError: true,
    content: [
      {
        type: 'text' as const,
        text: err instanceof Error ? err.message : String(err),
      },
    ],
  };
}

export function createLedgerMcpServer(
  repo: LedgerRepository,
  readOnly = false
): McpServer {
  const mcpServer = new McpServer({
    name: 'geek-ledger',
    version: '0.2.0',
  });

  // ========================================================================
  // Read-only tools (always registered)
  // ========================================================================

  mcpServer.registerTool(
    'get_budget_status',
    {
      title: 'Get Monthly Budget Status',
      description:
        'Query monthly budget pool utilization, remaining balance, and daily allowance for a given YYYY-MM month.',
      inputSchema: {
        yearMonth: z
          .string()
          .regex(/^\d{4}-\d{2}$/, 'Expected YYYY-MM format')
          .optional()
          .describe('Target month (YYYY-MM). Defaults to local current month.'),
        currentDate: z
          .string()
          .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
          .optional()
          .describe('Reference date (YYYY-MM-DD) for daily allowance calculation.'),
      },
    },
    async ({ yearMonth, currentDate }) => {
      try {
        const ym = yearMonth ?? getLocalYearMonthStr();
        const cd = currentDate ?? getLocalTodayDateStr();
        const status = repo.getMonthlyBudgetStatus(ym, cd);
        return jsonResult({ yearMonth: ym, currentDate: cd, ...status });
      } catch (err) {
        return errorResult(err);
      }
    }
  );

  mcpServer.registerTool(
    'list_transactions',
    {
      title: 'List Transactions',
      description:
        'List non-deleted transactions with optional filtering by month, type, budget pool, category, project tag, or keyword.',
      inputSchema: {
        limit: z.number().int().min(1).max(200).optional(),
        yearMonth: z
          .string()
          .regex(/^\d{4}-\d{2}$/, 'Expected YYYY-MM format')
          .optional(),
        poolId: z.string().optional(),
        categoryId: z.string().optional(),
        projectTagId: z.string().optional(),
        query: z.string().optional(),
        txType: z.enum(['EXPENSE', 'INCOME']).optional(),
      },
    },
    async ({ limit, yearMonth, poolId, categoryId, projectTagId, query, txType }) => {
      try {
        const normalizedQuery = query?.trim().toLowerCase() ?? '';
        const matched = repo.getAllTransactions(false).filter((tx) => {
          if (yearMonth && !tx.header.tx_date.startsWith(yearMonth)) {
            return false;
          }
          if (txType && tx.header.tx_type !== txType) {
            return false;
          }
          if (poolId && !tx.items.some((it) => it.budget_pool_id === poolId)) {
            return false;
          }
          if (categoryId && !tx.items.some((it) => it.category_id === categoryId)) {
            return false;
          }
          if (
            projectTagId &&
            !tx.items.some((it) => it.project_tag_id === projectTagId)
          ) {
            return false;
          }
          if (normalizedQuery) {
            const haystack = [
              tx.header.merchant_or_note ?? '',
              tx.header.raw_input_text ?? '',
              ...tx.items.map((it) => it.item_name ?? ''),
            ]
              .join(' ')
              .toLowerCase();
            if (!haystack.includes(normalizedQuery)) {
              return false;
            }
          }
          return true;
        });

        const maxRows = limit ?? 30;
        return jsonResult({
          count: Math.min(matched.length, maxRows),
          totalMatched: matched.length,
          transactions: matched.slice(0, maxRows),
        });
      } catch (err) {
        return errorResult(err);
      }
    }
  );

  mcpServer.registerTool(
    'list_pending_fx',
    {
      title: 'List Pending FX Transactions',
      description:
        'List foreign-currency transactions currently in PENDING_HOLD pre-authorization status awaiting settlement.',
      inputSchema: {},
    },
    async () => {
      try {
        const transactions = repo.getPendingFxTransactions();
        return jsonResult({ count: transactions.length, transactions });
      } catch (err) {
        return errorResult(err);
      }
    }
  );

  mcpServer.registerTool(
    'get_metadata',
    {
      title: 'Get Ledger Metadata',
      description:
        'Return budget pools, categories (with DSL keywords), project/scene tags, recurring rules, and app settings.',
      inputSchema: {},
    },
    async () => {
      try {
        const budgetPools = repo.db
          .prepare('SELECT * FROM budget_pools ORDER BY sort_order ASC')
          .all();
        const metadata = repo.getMetadata();
        const settings = repo.getSettings();
        return jsonResult({ budgetPools, ...metadata, settings });
      } catch (err) {
        return errorResult(err);
      }
    }
  );

  mcpServer.registerTool(
    'preview_dsl',
    {
      title: 'Preview Quick-Input DSL',
      description:
        'Parse a quick-input ledger DSL formula (e.g. "麦当劳 35.5-10 #饮食") without writing to the database.',
      inputSchema: {
        rawText: z.string().min(1),
        txDate: z
          .string()
          .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
          .optional(),
      },
    },
    async ({ rawText, txDate }) => {
      try {
        const { categories, projectTags } = repo.getMetadata();
        const parsed = parseQuickInputDsl(rawText, {
          categories,
          projectTags,
          txDate,
        });
        return jsonResult({ parsed });
      } catch (err) {
        return errorResult(err);
      }
    }
  );

  // ========================================================================
  // Write tools (disabled when readOnly === true)
  // ========================================================================

  if (!readOnly) {
    mcpServer.registerTool(
      'record_transaction_dsl',
      {
        title: 'Record Transaction via DSL',
        description:
          'Parse and persist a transaction using quick-input DSL (supports split items with +, inline math, discounts, = net overrides, #tags, and FX). Emits HLC sync oplog for Flutter sync.',
        inputSchema: {
          rawText: z.string().min(1),
          txDate: z
            .string()
            .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
            .optional(),
        },
      },
      async ({ rawText, txDate }) => {
        try {
          const transaction = repo.recordFromDsl(rawText, txDate);
          return jsonResult({ transaction });
        } catch (err) {
          return errorResult(err);
        }
      }
    );

    mcpServer.registerTool(
      'record_manual_transaction',
      {
        title: 'Record Manual Transaction',
        description:
          'Record a structured EXPENSE or INCOME transaction (CNY or foreign currency). Emits HLC sync oplog for Flutter sync.',
        inputSchema: {
          tx_type: z.enum(['EXPENSE', 'INCOME']),
          amount: z.string().min(1),
          merchant_or_note: z.string().min(1),
          tx_date: z
            .string()
            .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
            .optional(),
          discount: z.string().optional(),
          category_id: z.string().optional(),
          budget_pool_id: z.string().optional(),
          project_tag_id: z.string().nullable().optional(),
          currency: z.string().optional(),
          hold_amount_cny: z.string().optional(),
          fx_hold_ratio: z.string().optional(),
          fx_cashback_rate: z.string().optional(),
        },
      },
      async (args) => {
        try {
          const transaction = repo.recordManualTransaction(args);
          return jsonResult({ transaction });
        } catch (err) {
          return errorResult(err);
        }
      }
    );

    mcpServer.registerTool(
      'settle_fx_transaction',
      {
        title: 'Settle FX Transaction',
        description:
          'Settle a PENDING_HOLD foreign-currency transaction to SETTLED with the final CNY billed amount.',
        inputSchema: {
          txId: z.string().min(1),
          settledAmountCny: z.string().min(1),
          settledAt: z.string().optional(),
          cashbackRate: z.string().optional(),
        },
      },
      async ({ txId, settledAmountCny, settledAt, cashbackRate }) => {
        try {
          const transaction = repo.settleMastercardTransaction(
            txId,
            settledAmountCny,
            settledAt,
            cashbackRate
          );
          return jsonResult({ transaction });
        } catch (err) {
          return errorResult(err);
        }
      }
    );

    mcpServer.registerTool(
      'update_transaction',
      {
        title: 'Update Transaction',
        description:
          'Update fields of an existing transaction (re-allocating split discounts if totals change). Emits HLC sync oplog.',
        inputSchema: {
          txId: z.string().min(1),
          tx_date: z
            .string()
            .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
            .optional(),
          total_gross: z.string().optional(),
          payment_discount: z.string().optional(),
          total_net: z.string().optional(),
          merchant_or_note: z.string().optional(),
          category_id: z.string().optional(),
          budget_pool_id: z.string().optional(),
          project_tag_id: z.string().nullable().optional(),
        },
      },
      async ({ txId, ...patch }) => {
        try {
          const transaction = repo.updateTransaction(txId, patch);
          return jsonResult({ transaction });
        } catch (err) {
          return errorResult(err);
        }
      }
    );

    const batchDslSchema = z.object({
      mode: z.literal('dsl'),
      rawText: z.string().min(1),
      txDate: z
        .string()
        .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
        .optional(),
    });

    const batchManualSchema = z.object({
      mode: z.literal('manual'),
      tx_type: z.enum(['EXPENSE', 'INCOME']),
      amount: z.string().min(1),
      merchant_or_note: z.string().min(1),
      tx_date: z
        .string()
        .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected YYYY-MM-DD format')
        .optional(),
      discount: z.string().optional(),
      category_id: z.string().optional(),
      budget_pool_id: z.string().optional(),
      project_tag_id: z.string().nullable().optional(),
      currency: z.string().optional(),
      hold_amount_cny: z.string().optional(),
      fx_hold_ratio: z.string().optional(),
      fx_cashback_rate: z.string().optional(),
    });

    mcpServer.registerTool(
      'record_transactions_batch',
      {
        title: 'Record Transactions in Batch',
        description:
          'Atomically record multiple transactions (up to 100, mixing DSL and manual entries) in a single SQLite transaction. All entries succeed or roll back together, and every entry emits an HLC sync oplog for Flutter sync.',
        inputSchema: {
          entries: z
            .array(z.discriminatedUnion('mode', [batchDslSchema, batchManualSchema]))
            .min(1)
            .max(100),
        },
      },
      async ({ entries }) => {
        try {
          const transactions = repo.recordBatchTransactions(entries, 100);
          return jsonResult({ count: transactions.length, transactions });
        } catch (err) {
          return errorResult(err);
        }
      }
    );

    mcpServer.registerTool(
      'delete_transaction',
      {
        title: 'Delete Transaction (Soft)',
        description:
          'Soft-delete a transaction by ID (sets is_deleted=true and emits HLC sync oplog so Flutter devices reconcile cleanly).',
        inputSchema: {
          txId: z.string().min(1),
        },
      },
      async ({ txId }) => {
        try {
          const transaction = repo.deleteTransaction(txId);
          return jsonResult({ deleted: true, transaction });
        } catch (err) {
          return errorResult(err);
        }
      }
    );
  }

  return mcpServer;
}

export async function handleMcpHttpRequest(
  req: http.IncomingMessage,
  res: http.ServerResponse,
  parsedBody: unknown,
  options: McpHandlerOptions
): Promise<void> {
  if ((req.method ?? '').toUpperCase() !== 'POST') {
    res.statusCode = 405;
    res.setHeader('Content-Type', 'application/json; charset=utf-8');
    res.end(
      JSON.stringify({
        jsonrpc: '2.0',
        error: {
          code: -32000,
          message: 'Method not allowed in stateless MCP mode.',
        },
        id: null,
      })
    );
    return;
  }

  const mcpServer = createLedgerMcpServer(
    options.getRepo(),
    Boolean(options.readOnly)
  );
  const transport = new StreamableHTTPServerTransport({
    sessionIdGenerator: undefined,
    enableJsonResponse: true,
  });

  res.on('close', () => {
    transport.close().catch(() => {});
    mcpServer.close().catch(() => {});
  });

  try {
    await mcpServer.connect(transport);
    await transport.handleRequest(req, res, parsedBody);
  } catch (err) {
    if (!res.headersSent) {
      res.statusCode = 500;
      res.setHeader('Content-Type', 'application/json; charset=utf-8');
      res.end(
        JSON.stringify({
          jsonrpc: '2.0',
          error: {
            code: -32603,
            message: err instanceof Error ? err.message : 'Internal server error',
          },
          id: null,
        })
      );
    }
  }
}
