# SQL

## Measure
- Use production-size data. `EXPLAIN ANALYZE` really runs the statement: only on a copy, or on a read you know is cheap. Plain `EXPLAIN` elsewhere.
- Compare **rows read with rows returned**. 200,000 read for 20 returned is the gap, even at 40 ms today.
- Run it with typical and worst values: a common status, the biggest customer, a wide date range, page 500.
- Measure warm and cold. A query that is fast only from memory is slow for the first user.

## Try, in this order
1. Drop the query, or merge it with one that already ran.
2. Ask for fewer columns and rows. No `SELECT *` with text or JSON columns in lists.
3. Make the filter able to use an index: no function around the column (`DATE(created_at) = ?` becomes a range), no type or collation mismatch, no leading `%`. Use full-text search for "contains".
4. One composite index in the order equality → sort/range, covering the selected columns when the list is short. Check whether an existing index can be extended, and remove the one it replaces.
5. `OR` across columns: `UNION ALL` with duplicates handled. Correlated subquery: a join or a window function. "Exists?" is `EXISTS`, not `COUNT`.
6. Deep `OFFSET`: cursor pagination, or find the ids through the index first and then join the rows.
7. Aggregates over history: a summary table updated on write or on a schedule. State how old it may be.
8. Many small writes: batch them. Keep transactions short, with no outside calls inside.

## Traps
- A theory from reading the SQL is not a finding. Run old and new through `EXPLAIN` and a timed read on real data first: a "bad" `NOT IN` may already use the index well.
- A comparison that returns no rows is fast for the wrong reason. Check the row count of both versions before reading the times (wrong type name, wrong case, broken escaping).
- `WHERE id IN (subquery)` with an aggregate can start from the big table. Compare it with joining from the small side and `DISTINCT`.
- Each index slows writes and uses memory. Measure an insert/update too.
- Adding an index on a large live table can lock it or lag replicas. Give the size and the online method; the owner decides when.
- The planner chooses differently on small data. An index proven on 1,000 rows is not proven.
- Rewrites change results through `NULL`, duplicates, ties in `ORDER BY` and time zones. Compare full result sets, not only counts.
