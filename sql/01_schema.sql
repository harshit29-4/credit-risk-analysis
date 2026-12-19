-- Star schema for the loan analysis. Run by src/build_db.py, which first creates
-- the inputs: loans_clean (cleaned loans), fred_national (month + one column per
-- series) and fred_state (month, state_code, unemployment_rate).
--
-- Every dimension has one row per key, and each loan points to one row in each
-- dimension. DuckDB enforces the keys, so a bad load stops with an error.

-- ---------------------------------------------------------------- dimensions

CREATE TABLE dim_date (
    month         DATE PRIMARY KEY,      -- first day of the month
    year          INTEGER NOT NULL,
    quarter       INTEGER NOT NULL,
    month_number  INTEGER NOT NULL,
    month_name    VARCHAR NOT NULL,      -- Jan
    year_quarter  VARCHAR NOT NULL,      -- 2013-Q2
    year_month    VARCHAR NOT NULL       -- 2013-04
);
INSERT INTO dim_date
SELECT m::DATE, year(m), quarter(m), month(m), strftime(m, '%b'),
       year(m) || '-Q' || quarter(m), strftime(m, '%Y-%m')
FROM generate_series(DATE '2007-01-01', DATE '2020-12-01', INTERVAL 1 MONTH) AS months(m);

CREATE TABLE dim_grade (
    sub_grade       VARCHAR PRIMARY KEY, -- A1 (safest) to G5
    grade           VARCHAR NOT NULL,
    grade_rank      INTEGER NOT NULL,    -- 1 = A
    sub_grade_rank  INTEGER NOT NULL UNIQUE
);
INSERT INTO dim_grade
SELECT g || n, g, ascii(g) - 64, (ascii(g) - 65) * 5 + n
FROM unnest(['A', 'B', 'C', 'D', 'E', 'F', 'G']) AS grades(g), range(1, 6) AS steps(n);

CREATE TABLE dim_state (
    state_code  VARCHAR PRIMARY KEY,
    state_name  VARCHAR NOT NULL UNIQUE,
    region      VARCHAR NOT NULL,        -- US Census Bureau regions
    division    VARCHAR NOT NULL         -- US Census Bureau divisions
);
INSERT INTO dim_state VALUES
    ('CT', 'Connecticut', 'Northeast', 'New England'),
    ('MA', 'Massachusetts', 'Northeast', 'New England'),
    ('ME', 'Maine', 'Northeast', 'New England'),
    ('NH', 'New Hampshire', 'Northeast', 'New England'),
    ('RI', 'Rhode Island', 'Northeast', 'New England'),
    ('VT', 'Vermont', 'Northeast', 'New England'),
    ('NJ', 'New Jersey', 'Northeast', 'Middle Atlantic'),
    ('NY', 'New York', 'Northeast', 'Middle Atlantic'),
    ('PA', 'Pennsylvania', 'Northeast', 'Middle Atlantic'),
    ('IL', 'Illinois', 'Midwest', 'East North Central'),
    ('IN', 'Indiana', 'Midwest', 'East North Central'),
    ('MI', 'Michigan', 'Midwest', 'East North Central'),
    ('OH', 'Ohio', 'Midwest', 'East North Central'),
    ('WI', 'Wisconsin', 'Midwest', 'East North Central'),
    ('IA', 'Iowa', 'Midwest', 'West North Central'),
    ('KS', 'Kansas', 'Midwest', 'West North Central'),
    ('MN', 'Minnesota', 'Midwest', 'West North Central'),
    ('MO', 'Missouri', 'Midwest', 'West North Central'),
    ('ND', 'North Dakota', 'Midwest', 'West North Central'),
    ('NE', 'Nebraska', 'Midwest', 'West North Central'),
    ('SD', 'South Dakota', 'Midwest', 'West North Central'),
    ('DC', 'District of Columbia', 'South', 'South Atlantic'),
    ('DE', 'Delaware', 'South', 'South Atlantic'),
    ('FL', 'Florida', 'South', 'South Atlantic'),
    ('GA', 'Georgia', 'South', 'South Atlantic'),
    ('MD', 'Maryland', 'South', 'South Atlantic'),
    ('NC', 'North Carolina', 'South', 'South Atlantic'),
    ('SC', 'South Carolina', 'South', 'South Atlantic'),
    ('VA', 'Virginia', 'South', 'South Atlantic'),
    ('WV', 'West Virginia', 'South', 'South Atlantic'),
    ('AL', 'Alabama', 'South', 'East South Central'),
    ('KY', 'Kentucky', 'South', 'East South Central'),
    ('MS', 'Mississippi', 'South', 'East South Central'),
    ('TN', 'Tennessee', 'South', 'East South Central'),
    ('AR', 'Arkansas', 'South', 'West South Central'),
    ('LA', 'Louisiana', 'South', 'West South Central'),
    ('OK', 'Oklahoma', 'South', 'West South Central'),
    ('TX', 'Texas', 'South', 'West South Central'),
    ('AZ', 'Arizona', 'West', 'Mountain'),
    ('CO', 'Colorado', 'West', 'Mountain'),
    ('ID', 'Idaho', 'West', 'Mountain'),
    ('MT', 'Montana', 'West', 'Mountain'),
    ('NM', 'New Mexico', 'West', 'Mountain'),
    ('NV', 'Nevada', 'West', 'Mountain'),
    ('UT', 'Utah', 'West', 'Mountain'),
    ('WY', 'Wyoming', 'West', 'Mountain'),
    ('AK', 'Alaska', 'West', 'Pacific'),
    ('CA', 'California', 'West', 'Pacific'),
    ('HI', 'Hawaii', 'West', 'Pacific'),
    ('OR', 'Oregon', 'West', 'Pacific'),
    ('WA', 'Washington', 'West', 'Pacific');

CREATE TABLE dim_purpose (
    purpose        VARCHAR PRIMARY KEY,
    purpose_name   VARCHAR NOT NULL UNIQUE,
    purpose_group  VARCHAR NOT NULL      -- our own grouping
);
INSERT INTO dim_purpose VALUES
    ('debt_consolidation', 'Debt consolidation', 'Refinancing debt'),
    ('credit_card', 'Credit card payoff', 'Refinancing debt'),
    ('home_improvement', 'Home improvement', 'Home'),
    ('house', 'House purchase', 'Home'),
    ('moving', 'Moving', 'Home'),
    ('renewable_energy', 'Renewable energy', 'Home'),
    ('car', 'Car', 'Purchases and events'),
    ('major_purchase', 'Major purchase', 'Purchases and events'),
    ('vacation', 'Vacation', 'Purchases and events'),
    ('wedding', 'Wedding', 'Purchases and events'),
    ('medical', 'Medical', 'Medical'),
    ('small_business', 'Small business', 'Small business'),
    ('other', 'Other', 'Other');

-- ------------------------------------------------------------------- economy

CREATE TABLE econ_monthly (
    month              DATE PRIMARY KEY REFERENCES dim_date (month),
    unemployment_rate  DOUBLE NOT NULL,  -- UNRATE, %
    fed_funds_rate     DOUBLE NOT NULL,  -- FEDFUNDS, %
    cpi                DOUBLE NOT NULL,  -- CPIAUCSL, index
    house_price_index  DOUBLE NOT NULL,  -- HPIPONM226S, index
    recession          BOOLEAN NOT NULL  -- USREC
);
INSERT INTO econ_monthly
SELECT month, UNRATE, FEDFUNDS, CPIAUCSL, HPIPONM226S, USREC = 1
FROM fred_national
WHERE month IN (SELECT month FROM dim_date);

CREATE TABLE econ_state_monthly (
    state_code         VARCHAR REFERENCES dim_state (state_code),
    month              DATE REFERENCES dim_date (month),
    unemployment_rate  DOUBLE NOT NULL,  -- %
    PRIMARY KEY (state_code, month)
);
INSERT INTO econ_state_monthly
SELECT state_code, month, unemployment_rate
FROM fred_state
WHERE month IN (SELECT month FROM dim_date);

-- --------------------------------------------------------------------- loans

-- One row per loan, all years. Use the view loans_in_scope for the core analysis.
-- Less-used source columns stay in data/interim/loans.parquet; join on loan_id = id.
CREATE TABLE fact_loans (
    loan_id                 BIGINT PRIMARY KEY,
    -- links
    issue_month             DATE NOT NULL REFERENCES dim_date (month),
    last_payment_month      DATE REFERENCES dim_date (month),
    sub_grade               VARCHAR NOT NULL REFERENCES dim_grade (sub_grade),
    state_code              VARCHAR NOT NULL REFERENCES dim_state (state_code),
    purpose                 VARCHAR NOT NULL REFERENCES dim_purpose (purpose),
    -- flags
    in_scope                BOOLEAN NOT NULL,
    joint_flag              BOOLEAN NOT NULL,
    outside_credit_policy   BOOLEAN NOT NULL,
    -- known at issue
    term_months             INTEGER NOT NULL,
    funded_amnt             DOUBLE NOT NULL,
    int_rate                DOUBLE NOT NULL,
    installment             DOUBLE NOT NULL,
    fico_score              DOUBLE NOT NULL,
    dti                     DOUBLE,
    annual_income           DOUBLE,
    emp_length_years        INTEGER,
    home_ownership          VARCHAR NOT NULL,
    verification_status     VARCHAR NOT NULL,
    credit_history_months   INTEGER,
    revol_util              DOUBLE,
    open_acc                DOUBLE,
    delinq_2yrs             DOUBLE,
    inq_last_6mths          DOUBLE,
    pub_rec                 DOUBLE,
    fico_band               VARCHAR NOT NULL,
    dti_band                VARCHAR NOT NULL,
    income_band             VARCHAR NOT NULL,
    rate_band               VARCHAR NOT NULL,
    -- outcome, only known after issue. Defined in docs/risk_definitions.md
    loan_status             VARCHAR NOT NULL,   -- as of March 2019, without the credit policy prefix
    outcome                 VARCHAR NOT NULL CHECK (outcome IN ('default', 'paid', 'open')),
    default_flag            BOOLEAN NOT NULL,
    censored_flag           BOOLEAN NOT NULL,
    late_flag               BOOLEAN NOT NULL,   -- open and 16 to 120 days behind
    never_paid_flag         BOOLEAN NOT NULL,
    settled_flag            BOOLEAN NOT NULL,   -- borrower agreed to settle the debt for less
    time_to_default_months  INTEGER,
    months_on_book          INTEGER NOT NULL,
    out_prncp               DOUBLE NOT NULL,    -- principal still owed on open loans
    total_rec_prncp         DOUBLE NOT NULL,
    total_rec_int           DOUBLE NOT NULL,
    ead                     DOUBLE,
    net_recovery            DOUBLE,
    lgd                     DOUBLE CHECK (lgd BETWEEN 0 AND 1),
    realised_loss           DOUBLE
);
INSERT INTO fact_loans BY NAME
SELECT id::BIGINT AS loan_id, issue_date AS issue_month, last_payment_date AS last_payment_month,
       sub_grade, addr_state AS state_code, purpose_clean AS purpose,
       in_scope, joint_flag, outside_credit_policy,
       term_months, funded_amnt, int_rate, installment, fico_score,
       dti_clean AS dti, annual_inc_clean AS annual_income, emp_length_years,
       home_ownership_clean AS home_ownership, verification_status, credit_history_months,
       revol_util, open_acc, delinq_2yrs, inq_last_6mths, pub_rec,
       fico_band, dti_band, income_band, rate_band,
       status_clean AS loan_status, outcome, default_flag, censored_flag,
       list_contains(getvariable('late_statuses'), status_clean) AS late_flag,
       never_paid_flag, coalesce(debt_settlement_flag = 'Y', false) AS settled_flag, time_to_default_months,
       months_on_book, out_prncp, total_rec_prncp, total_rec_int, ead, net_recovery, lgd, realised_loss
FROM loans_clean
ORDER BY issue_date, id::BIGINT;

CREATE VIEW loans_in_scope AS
SELECT * EXCLUDE (in_scope) FROM fact_loans WHERE in_scope;
