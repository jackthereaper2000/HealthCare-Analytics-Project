import hashlib, json, re, shutil, sys
from pathlib import Path
import pandas as pd

SERVER = r"DESKTOP-6MECRBF\SQLEXPRESS"
DRIVER = "ODBC Driver 17 for SQL Server"
DB = "Healthcare_Analytics"
BASE = Path(r"C:\HealthcareDW")
DATA = Path(r"C:\SQLData")
MANIFEST = BASE / "manifest.json"

FILES = {
 "Bronze_Claims_Header.csv": ("Bronze.Bronze_Claims_Header",
   "Claim_ID,Member_ID,Provider_ID,Payer,Specialty,Billed_Amount,Claim_Status,Service_Date"),
 "Messy_Members.csv": ("Bronze.Bronze_Members", "Member_ID,Member_Name,DOB,State,Payer"),
 "Messy_Providers.csv": ("Bronze.Bronze_Providers", "Provider_ID,Specialty,NPI"),
 "Messy_Payments.csv": ("Bronze.Bronze_Payments", "Claim_ID,Paid_Amount"),
 "Messy_Denials.csv": ("Bronze.Bronze_Denials", "Denial_ID,Claim_ID,Denial_Category"),
}

def run(cur, sql):
    cur.execute(sql)
    while cur.nextset():
        pass

def main():
    hashes, rows = {}, {}
    for name, (table, header) in FILES.items():
        new, path = DATA / "incoming" / name, DATA / name
        matches = sorted((DATA / "incoming").glob(Path(name).stem + "*.csv"),
                         key=lambda f: f.stat().st_mtime)
        if matches:
            shutil.copy2(matches[-1], path)
            print("using", matches[-1].name)
        df = pd.read_csv(path, dtype=str, encoding="utf-8-sig", keep_default_na=False)
        if [c.strip() for c in df.columns] != header.split(",") or df.empty:
            raise ValueError(f"{name}: wrong header or empty: {list(df.columns)}")
        rows[name] = len(df)
        hashes[name] = hashlib.sha256(path.read_bytes()).hexdigest()
        print(f"{name}: {len(df)} rows OK")

    if "--stage-only" in sys.argv:
        print("stage-only check finished OK")
        return
    old = json.loads(MANIFEST.read_text()) if MANIFEST.exists() else {}
    if old == hashes and "--force" not in sys.argv:
        print("No new data")
        return

    import pyodbc
    conn = pyodbc.connect(f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DB};"
                          "Trusted_Connection=yes;TrustServerCertificate=yes", autocommit=True)
    cur = conn.cursor()
    for name, (table, _) in FILES.items():
        run(cur, f"TRUNCATE TABLE {table}")
        run(cur, f"BULK INSERT {table} FROM '{DATA / name}' "
                 "WITH (FORMAT='CSV', FIRSTROW=2, FIELDQUOTE='\"', CODEPAGE='65001')")
        n = cur.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
        print(f"{table}: {n} of {rows[name]} loaded")
        if n != rows[name]:
            raise ValueError("Row count mismatch")

    for script in ("02_silver_refresh.sql", "03_gold_build.sql"):
        text = (BASE / "sql" / script).read_text(encoding="utf-8-sig")
        text = re.sub(r"--[^\n]*", "", text)
        for stmt in filter(str.strip, text.split(";")):
            run(cur, stmt)
        print(script, "done")

    run(cur, """IF OBJECT_ID('Gold.Pipeline_Run_Log') IS NULL
        CREATE TABLE Gold.Pipeline_Run_Log (Run_ID INT IDENTITY PRIMARY KEY,
        Run_Time DATETIME2 DEFAULT SYSDATETIME(), Status VARCHAR(20), Fact_Rows INT)""")
    fact = cur.execute("SELECT COUNT(*) FROM Gold.Fact_Claims").fetchone()[0]
    stg = cur.execute("SELECT COUNT(*) FROM Gold.Stg_Claims").fetchone()[0]
    status = "SUCCESS" if fact == stg else "MISMATCH"
    cur.execute("INSERT INTO Gold.Pipeline_Run_Log (Status, Fact_Rows) VALUES (?,?)", status, fact)
    if status == "SUCCESS":
        MANIFEST.write_text(json.dumps(hashes))
    print(status, "- Fact_Claims rows:", fact)

main()
