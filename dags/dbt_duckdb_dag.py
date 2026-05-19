from datetime import datetime
from airflow import DAG
from airflow.operators.bash import BashOperator

DBT_PROJECT_DIR = "/mnt/c/Users/hoangcode/OneDrive/PROJECT_INDIVIDUAL/claude-skills/dbt-duckdb"
DBT_BIN = "/home/hoangcode/hoangcode/airflow/.venv/bin/dbt"
DBT_FLAGS = f"--project-dir {DBT_PROJECT_DIR} --profiles-dir /home/hoangcode/.dbt"

with DAG(
    dag_id="dbt_duckdb_pipeline",
    description="Run and test the dbt-duckdb project (seed → staging → marts → test)",
    start_date=datetime(2024, 1, 1),
    schedule="@daily",
    catchup=False,
    tags=["dbt", "duckdb"],
) as dag:

    seed = BashOperator(
        task_id="dbt_seed",
        bash_command=f"{DBT_BIN} seed {DBT_FLAGS}",
    )

    run_staging = BashOperator(
        task_id="dbt_run_staging",
        bash_command=f"{DBT_BIN} run {DBT_FLAGS} --select staging",
    )

    run_marts = BashOperator(
        task_id="dbt_run_marts",
        bash_command=f"{DBT_BIN} run {DBT_FLAGS} --select marts",
    )

    test = BashOperator(
        task_id="dbt_test",
        bash_command=f"{DBT_BIN} test {DBT_FLAGS}",
    )

    seed >> run_staging >> run_marts >> test
