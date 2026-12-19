/*
  Maven Toys Data Warehouse
  Checks to run after the ETL finishes. Expected results are in the comments.
*/
USE MavenToysDW;
GO

-- 1. Rows read, loaded and rejected for every table (Status must be OK on every line)
SELECT * FROM etl.vw_Reconciliation;

-- 2. Totals must match the source files
SELECT SUM(Revenue)  AS TotalRevenue,   -- expected 14444572.35
       SUM(Profit)   AS TotalProfit,    -- expected 4014029.00
       SUM(Units)    AS TotalUnits      -- expected 1090565
FROM dw.FactSales;

SELECT SUM(StockValueCost) AS InventoryValue,                -- expected 300209.58
       SUM(CAST(IsOutOfStock AS INT)) AS OutOfStockRows      -- expected 77
FROM dw.FactInventory;

SELECT SUM(TargetRevenue) AS TotalTarget FROM dw.FactSalesTarget;   -- expected 5852127.58

-- 3. Date range
SELECT MIN(FullDate) AS FirstDay, MAX(FullDate) AS LastDay, COUNT(*) AS Days   -- 2022-01-01, 2023-09-30, 638
FROM dw.DimDate;

-- 4. Typo fix check (must return 0 rows)
SELECT * FROM dw.DimStore WHERE City LIKE '%Cuidad%';

-- 5. Store and product pairs sold but missing from the inventory file
SELECT COUNT(*) AS PairsWithoutInventory      -- expected 41
FROM (SELECT DISTINCT StoreKey, ProductKey FROM dw.FactSales) AS s
LEFT JOIN dw.FactInventory AS i
       ON i.StoreKey = s.StoreKey AND i.ProductKey = s.ProductKey
WHERE i.InventoryKey IS NULL;

SELECT COUNT(*) AS SalesRowsWithoutInventory  -- expected 6232
FROM dw.FactSales AS f
LEFT JOIN dw.FactInventory AS i
       ON i.StoreKey = f.StoreKey AND i.ProductKey = f.ProductKey
WHERE i.InventoryKey IS NULL;

-- 6. Units of 15 or more (kept, listed for the report)
SELECT COUNT(*) AS HighQuantityRows           -- expected 109
FROM dw.FactSales WHERE Units >= 15;

-- 7. Re-run test: record these counts, run the master package again, counts must be identical
SELECT (SELECT COUNT(*) FROM dw.FactSales)     AS FactSalesRows,       -- expected 829262
       (SELECT COUNT(*) FROM dw.FactInventory) AS FactInventoryRows,   -- expected 1593
       (SELECT COUNT(*) FROM dw.DimProduct)    AS DimProductRows,      -- expected 35
       (SELECT COUNT(*) FROM dw.DimStore)      AS DimStoreRows;        -- expected 50
