
IF DB_ID('MavenToysDW') IS NULL
    CREATE DATABASE MavenToysDW;
GO
USE MavenToysDW;
GO

/* ---------- 1. Schemas ---------- */
IF SCHEMA_ID('stg') IS NULL EXEC('CREATE SCHEMA stg');
IF SCHEMA_ID('dw')  IS NULL EXEC('CREATE SCHEMA dw');
IF SCHEMA_ID('etl') IS NULL EXEC('CREATE SCHEMA etl');
GO

/* ---------- 2. Drop existing objects (so the script can be re-run) ---------- */
DROP VIEW IF EXISTS etl.vw_Reconciliation;
DROP PROCEDURE IF EXISTS etl.usp_ResetWarehouse;

DROP TABLE IF EXISTS dw.FactSales;
DROP TABLE IF EXISTS dw.FactInventory;
DROP TABLE IF EXISTS dw.FactSalesTarget;
DROP TABLE IF EXISTS dw.DimDate;
DROP TABLE IF EXISTS dw.DimProduct;
DROP TABLE IF EXISTS dw.DimStore;
DROP TABLE IF EXISTS dw.DimGeography;

DROP TABLE IF EXISTS stg.Sales;
DROP TABLE IF EXISTS stg.Products;
DROP TABLE IF EXISTS stg.Stores;
DROP TABLE IF EXISTS stg.Inventory;
DROP TABLE IF EXISTS stg.Calendar;
DROP TABLE IF EXISTS stg.CityRegion;
DROP TABLE IF EXISTS stg.SalesTargets;

DROP TABLE IF EXISTS etl.Reject_Sales;
DROP TABLE IF EXISTS etl.Reject_Inventory;
DROP TABLE IF EXISTS etl.Reject_Products;
DROP TABLE IF EXISTS etl.Reject_Stores;
GO

/* ---------- 3. Staging tables (raw text, same column names as the files) ---------- */
CREATE TABLE stg.Sales (
    Sale_ID     VARCHAR(20),
    [Date]      VARCHAR(20),
    Store_ID    VARCHAR(10),
    Product_ID  VARCHAR(10),
    Units       VARCHAR(10)
);

CREATE TABLE stg.Products (
    Product_ID       VARCHAR(10),
    Product_Name     VARCHAR(100),
    Product_Category VARCHAR(50),
    Product_Cost     VARCHAR(20),
    Product_Price    VARCHAR(20)
);

CREATE TABLE stg.Stores (
    Store_ID        VARCHAR(10),
    Store_Name      VARCHAR(100),
    Store_City      VARCHAR(50),
    Store_Location  VARCHAR(30),
    Store_Open_Date VARCHAR(20)
);

CREATE TABLE stg.Inventory (
    Store_ID      VARCHAR(10),
    Product_ID    VARCHAR(10),
    Stock_On_Hand VARCHAR(10)
);

CREATE TABLE stg.Calendar (
    [Date] VARCHAR(20)
);

CREATE TABLE stg.CityRegion (
    City   VARCHAR(50),
    State  VARCHAR(50),
    Region VARCHAR(30)
);

CREATE TABLE stg.SalesTargets (
    [Month]        VARCHAR(20),
    Store_ID       VARCHAR(10),
    Target_Revenue VARCHAR(20)
);
GO

/* ---------- 4. Dimension tables ---------- */
CREATE TABLE dw.DimDate (
    DateKey       INT         NOT NULL,   -- yyyymmdd, for example 20220131
    FullDate      DATE        NOT NULL,
    [Year]        SMALLINT    NOT NULL,
    [Quarter]     TINYINT     NOT NULL,
    QuarterName   VARCHAR(2)  NOT NULL,   -- Q1 to Q4
    MonthNumber   TINYINT     NOT NULL,
    MonthName     VARCHAR(15) NOT NULL,
    YearMonth     CHAR(7)     NOT NULL,   -- 2022-01
    DayOfMonth    TINYINT     NOT NULL,
    WeekdayNumber TINYINT     NOT NULL,   -- 1 = Monday, 7 = Sunday
    WeekdayName   VARCHAR(15) NOT NULL,
    IsWeekend     BIT         NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY (DateKey),
    CONSTRAINT UQ_DimDate_FullDate UNIQUE (FullDate)
);

CREATE TABLE dw.DimProduct (
    ProductKey   INT IDENTITY(1,1) NOT NULL,   -- surrogate key
    ProductID    INT           NOT NULL,       -- business key from the source
    ProductName  VARCHAR(100)  NOT NULL,
    Category     VARCHAR(50)   NOT NULL,
    UnitCost     DECIMAL(10,2) NOT NULL,
    UnitPrice    DECIMAL(10,2) NOT NULL,
    UnitProfit   AS (UnitPrice - UnitCost) PERSISTED,
    CONSTRAINT PK_DimProduct PRIMARY KEY (ProductKey),
    CONSTRAINT UQ_DimProduct_ProductID UNIQUE (ProductID)
);

CREATE TABLE dw.DimStore (
    StoreKey     INT IDENTITY(1,1) NOT NULL,   -- surrogate key
    StoreID      INT          NOT NULL,        -- business key from the source
    StoreName    VARCHAR(100) NOT NULL,
    City         VARCHAR(50)  NOT NULL,
    LocationType VARCHAR(30)  NOT NULL,        -- Downtown, Commercial, Residential, Airport
    OpenDate     DATE         NOT NULL,
    CONSTRAINT PK_DimStore PRIMARY KEY (StoreKey),
    CONSTRAINT UQ_DimStore_StoreID UNIQUE (StoreID)
);

CREATE TABLE dw.DimGeography (
    GeographyKey INT IDENTITY(1,1) NOT NULL,   -- surrogate key
    City         VARCHAR(50) NOT NULL,
    State        VARCHAR(50) NOT NULL,
    Region       VARCHAR(30) NOT NULL,
    Country      VARCHAR(30) NOT NULL CONSTRAINT DF_DimGeography_Country DEFAULT ('Mexico'),
    CONSTRAINT PK_DimGeography PRIMARY KEY (GeographyKey),
    CONSTRAINT UQ_DimGeography_City UNIQUE (City)
);
GO

/* ---------- 5. Fact tables ---------- */
-- Grain: one row per sale transaction
CREATE TABLE dw.FactSales (
    SalesKey     BIGINT IDENTITY(1,1) NOT NULL,
    SaleID       INT           NOT NULL,       -- degenerate dimension (source Sale_ID)
    DateKey      INT           NOT NULL,
    ProductKey   INT           NOT NULL,
    StoreKey     INT           NOT NULL,
    GeographyKey INT           NOT NULL,
    Units        INT           NOT NULL,
    UnitCost     DECIMAL(10,2) NOT NULL,
    UnitPrice    DECIMAL(10,2) NOT NULL,
    Revenue      DECIMAL(12,2) NOT NULL,       -- Units x UnitPrice
    Cost         DECIMAL(12,2) NOT NULL,       -- Units x UnitCost
    Profit       DECIMAL(12,2) NOT NULL,       -- Revenue - Cost
    CONSTRAINT PK_FactSales PRIMARY KEY (SalesKey),
    CONSTRAINT FK_FactSales_Date      FOREIGN KEY (DateKey)      REFERENCES dw.DimDate (DateKey),
    CONSTRAINT FK_FactSales_Product   FOREIGN KEY (ProductKey)   REFERENCES dw.DimProduct (ProductKey),
    CONSTRAINT FK_FactSales_Store     FOREIGN KEY (StoreKey)     REFERENCES dw.DimStore (StoreKey),
    CONSTRAINT FK_FactSales_Geography FOREIGN KEY (GeographyKey) REFERENCES dw.DimGeography (GeographyKey)
);

-- Grain: one row per store and product (stock level on the snapshot date)
CREATE TABLE dw.FactInventory (
    InventoryKey    INT IDENTITY(1,1) NOT NULL,
    SnapshotDateKey INT           NOT NULL,    -- 20230930, the last day of the data
    ProductKey      INT           NOT NULL,
    StoreKey        INT           NOT NULL,
    GeographyKey    INT           NOT NULL,
    StockOnHand     INT           NOT NULL,
    StockValueCost  DECIMAL(12,2) NOT NULL,    -- StockOnHand x UnitCost
    IsOutOfStock    BIT           NOT NULL,    -- 1 when StockOnHand = 0
    CONSTRAINT PK_FactInventory PRIMARY KEY (InventoryKey),
    CONSTRAINT FK_FactInventory_Date      FOREIGN KEY (SnapshotDateKey) REFERENCES dw.DimDate (DateKey),
    CONSTRAINT FK_FactInventory_Product   FOREIGN KEY (ProductKey)      REFERENCES dw.DimProduct (ProductKey),
    CONSTRAINT FK_FactInventory_Store     FOREIGN KEY (StoreKey)        REFERENCES dw.DimStore (StoreKey),
    CONSTRAINT FK_FactInventory_Geography FOREIGN KEY (GeographyKey)    REFERENCES dw.DimGeography (GeographyKey)
);

-- Grain: one row per store and month (revenue target)
CREATE TABLE dw.FactSalesTarget (
    TargetKey     INT IDENTITY(1,1) NOT NULL,
    DateKey       INT           NOT NULL,      -- first day of the month
    StoreKey      INT           NOT NULL,
    GeographyKey  INT           NOT NULL,
    TargetRevenue DECIMAL(12,2) NOT NULL,
    CONSTRAINT PK_FactSalesTarget PRIMARY KEY (TargetKey),
    CONSTRAINT FK_FactSalesTarget_Date      FOREIGN KEY (DateKey)      REFERENCES dw.DimDate (DateKey),
    CONSTRAINT FK_FactSalesTarget_Store     FOREIGN KEY (StoreKey)     REFERENCES dw.DimStore (StoreKey),
    CONSTRAINT FK_FactSalesTarget_Geography FOREIGN KEY (GeographyKey) REFERENCES dw.DimGeography (GeographyKey)
);

CREATE INDEX IX_FactSales_DateKey    ON dw.FactSales (DateKey);
CREATE INDEX IX_FactSales_ProductKey ON dw.FactSales (ProductKey);
CREATE INDEX IX_FactSales_StoreKey   ON dw.FactSales (StoreKey);
GO

/* ---------- 6. Reject tables (rows that fail a cleaning rule) ---------- */
CREATE TABLE etl.Reject_Sales (
    RejectID     INT IDENTITY(1,1) PRIMARY KEY,
    Sale_ID      VARCHAR(20),
    [Date]       VARCHAR(20),
    Store_ID     VARCHAR(10),
    Product_ID   VARCHAR(10),
    Units        VARCHAR(10),
    RejectReason VARCHAR(100),
    RejectDate   DATETIME NOT NULL DEFAULT (GETDATE())
);

CREATE TABLE etl.Reject_Inventory (
    RejectID      INT IDENTITY(1,1) PRIMARY KEY,
    Store_ID      VARCHAR(10),
    Product_ID    VARCHAR(10),
    Stock_On_Hand VARCHAR(10),
    RejectReason  VARCHAR(100),
    RejectDate    DATETIME NOT NULL DEFAULT (GETDATE())
);

CREATE TABLE etl.Reject_Products (
    RejectID         INT IDENTITY(1,1) PRIMARY KEY,
    Product_ID       VARCHAR(10),
    Product_Name     VARCHAR(100),
    Product_Category VARCHAR(50),
    Product_Cost     VARCHAR(20),
    Product_Price    VARCHAR(20),
    RejectReason     VARCHAR(100),
    RejectDate       DATETIME NOT NULL DEFAULT (GETDATE())
);

CREATE TABLE etl.Reject_Stores (
    RejectID        INT IDENTITY(1,1) PRIMARY KEY,
    Store_ID        VARCHAR(10),
    Store_Name      VARCHAR(100),
    Store_City      VARCHAR(50),
    Store_Location  VARCHAR(30),
    Store_Open_Date VARCHAR(20),
    RejectReason    VARCHAR(100),
    RejectDate      DATETIME NOT NULL DEFAULT (GETDATE())
);
GO

/* ---------- 7. Reset procedure (makes the packages re-runnable) ---------- */
-- Run at the start of every ETL run. Empties facts, dimensions, staging and
-- reject tables, and restarts the surrogate keys from 1.
CREATE PROCEDURE etl.usp_ResetWarehouse
AS
BEGIN
    SET NOCOUNT ON;

    TRUNCATE TABLE dw.FactSales;
    TRUNCATE TABLE dw.FactInventory;
    TRUNCATE TABLE dw.FactSalesTarget;

    DELETE FROM dw.DimDate;
    DELETE FROM dw.DimProduct;
    DELETE FROM dw.DimStore;
    DELETE FROM dw.DimGeography;
    DBCC CHECKIDENT ('dw.DimProduct',   RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dw.DimStore',     RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dw.DimGeography', RESEED, 0) WITH NO_INFOMSGS;

    TRUNCATE TABLE stg.Sales;
    TRUNCATE TABLE stg.Products;
    TRUNCATE TABLE stg.Stores;
    TRUNCATE TABLE stg.Inventory;
    TRUNCATE TABLE stg.Calendar;
    TRUNCATE TABLE stg.CityRegion;
    TRUNCATE TABLE stg.SalesTargets;

    TRUNCATE TABLE etl.Reject_Sales;
    TRUNCATE TABLE etl.Reject_Inventory;
    TRUNCATE TABLE etl.Reject_Products;
    TRUNCATE TABLE etl.Reject_Stores;
END;
GO

/* ---------- 8. Reconciliation view (rows read, loaded, rejected) ---------- */
CREATE VIEW etl.vw_Reconciliation
AS
SELECT TableName, RowsRead, RowsLoaded, RowsRejected,
       RowsRead - RowsLoaded - RowsRejected AS Difference,
       CASE WHEN RowsRead - RowsLoaded - RowsRejected = 0 THEN 'OK' ELSE 'CHECK' END AS Status
FROM (
    SELECT 'DimDate' AS TableName,
           (SELECT COUNT(*) FROM stg.Calendar)   AS RowsRead,
           (SELECT COUNT(*) FROM dw.DimDate)     AS RowsLoaded,
           0                                     AS RowsRejected
    UNION ALL
    SELECT 'DimProduct',
           (SELECT COUNT(*) FROM stg.Products),
           (SELECT COUNT(*) FROM dw.DimProduct),
           (SELECT COUNT(*) FROM etl.Reject_Products)
    UNION ALL
    SELECT 'DimStore',
           (SELECT COUNT(*) FROM stg.Stores),
           (SELECT COUNT(*) FROM dw.DimStore),
           (SELECT COUNT(*) FROM etl.Reject_Stores)
    UNION ALL
    SELECT 'DimGeography',
           (SELECT COUNT(*) FROM stg.CityRegion),
           (SELECT COUNT(*) FROM dw.DimGeography),
           0
    UNION ALL
    SELECT 'FactSales',
           (SELECT COUNT(*) FROM stg.Sales),
           (SELECT COUNT(*) FROM dw.FactSales),
           (SELECT COUNT(*) FROM etl.Reject_Sales)
    UNION ALL
    SELECT 'FactInventory',
           (SELECT COUNT(*) FROM stg.Inventory),
           (SELECT COUNT(*) FROM dw.FactInventory),
           (SELECT COUNT(*) FROM etl.Reject_Inventory)
    UNION ALL
    SELECT 'FactSalesTarget',
           (SELECT COUNT(*) FROM stg.SalesTargets),
           (SELECT COUNT(*) FROM dw.FactSalesTarget),
           0
) AS r;
GO
