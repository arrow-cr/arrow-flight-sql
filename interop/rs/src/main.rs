use std::collections::HashMap;
use std::sync::Arc;

use arrow_array::{
    Array, ArrayRef, BinaryArray, BinaryViewArray, BooleanArray, Float64Array, Int64Array,
    RecordBatch, StringArray, StringViewArray, UInt32Array,
};
use arrow_flight::sql::client::FlightSqlServiceClient;
use arrow_flight::sql::{CommandGetDbSchemas, CommandGetTables, SqlInfo};
use arrow_flight::{FlightInfo, IpcMessage};
use arrow_schema::{DataType, Field, Schema};
use futures::TryStreamExt;
use tonic::transport::Channel;

fn extract_str(arr: &ArrayRef, idx: usize) -> Option<String> {
    if arr.is_null(idx) {
        return None;
    }
    if let Some(a) = arr.as_any().downcast_ref::<StringArray>() {
        Some(a.value(idx).to_string())
    } else if let Some(a) = arr.as_any().downcast_ref::<StringViewArray>() {
        Some(a.value(idx).to_string())
    } else {
        panic!("Expected Utf8 or Utf8View array, got {:?}", arr.data_type());
    }
}

fn extract_bin(arr: &ArrayRef, idx: usize) -> Option<Vec<u8>> {
    if arr.is_null(idx) {
        return None;
    }
    if let Some(a) = arr.as_any().downcast_ref::<BinaryArray>() {
        Some(a.value(idx).to_vec())
    } else if let Some(a) = arr.as_any().downcast_ref::<BinaryViewArray>() {
        Some(a.value(idx).to_vec())
    } else {
        panic!("Expected Binary or BinaryView array, got {:?}", arr.data_type());
    }
}

async fn fetch_all_batches(
    client: &mut FlightSqlServiceClient<Channel>,
    info: FlightInfo,
) -> Result<Vec<RecordBatch>, Box<dyn std::error::Error>> {
    let mut all = Vec::new();
    for ep in info.endpoint {
        let ticket = ep.ticket.expect("FlightEndpoint missing ticket");
        let stream = client.do_get(ticket).await?;
        let batches: Vec<RecordBatch> = stream.try_collect().await?;
        all.extend(batches);
    }
    Ok(all)
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 2 {
        eprintln!("Usage: {} <port>", args[0]);
        std::process::exit(2);
    }
    let port: u16 = args[1].parse()?;
    let endpoint = format!("http://127.0.0.1:{port}");
    let channel = Channel::from_shared(endpoint)?.connect().await?;
    let mut client = FlightSqlServiceClient::new(channel);

    // ------------------------------------------------------------------
    // 1. Ad-hoc SQL: SELECT + WHERE + ORDER BY (ints, floats, strings, nulls)
    // ------------------------------------------------------------------
    let q1_info = client
        .execute(
            "SELECT order_id, customer_id, amount, status, note FROM orders WHERE order_id >= 102 ORDER BY order_id ASC".to_string(),
            None,
        )
        .await?;
    let q1_schema = q1_info.clone().try_decode_schema()?;
    assert_eq!(
        q1_schema
            .fields()
            .iter()
            .map(|f| f.name().as_str())
            .collect::<Vec<_>>(),
        vec!["order_id", "customer_id", "amount", "status", "note"]
    );
    let q1_batches = fetch_all_batches(&mut client, q1_info).await?;
    let exp_q1: Vec<(i64, i64, Option<f64>, Option<&str>, Option<&str>)> = vec![
        (102, 2, Some(45.0), Some("paid"), None),
        (103, 1, Some(80.25), Some("paid"), Some("outline_order_note_over_12_bytes")),
        (104, 3, None, Some("pending"), Some("hold")),
        (105, 4, Some(250.0), Some("paid"), Some("priority_shipping_note")),
        (106, 2, Some(55.0), None, Some("ok")),
    ];
    let mut q1_rows = Vec::new();
    for b in &q1_batches {
        let oid = b.column(0).as_any().downcast_ref::<Int64Array>().unwrap();
        let cid = b.column(1).as_any().downcast_ref::<Int64Array>().unwrap();
        let amt = b.column(2).as_any().downcast_ref::<Float64Array>().unwrap();
        for i in 0..b.num_rows() {
            q1_rows.push((
                oid.value(i),
                cid.value(i),
                if amt.is_null(i) { None } else { Some(amt.value(i)) },
                extract_str(b.column(3), i),
                extract_str(b.column(4), i),
            ));
        }
    }
    assert_eq!(q1_rows.len(), exp_q1.len(), "Q1 row count");
    for (idx, (got, exp)) in q1_rows.iter().zip(exp_q1.iter()).enumerate() {
        assert_eq!(got.0, exp.0, "Q1 order_id[{idx}]");
        assert_eq!(got.1, exp.1, "Q1 customer_id[{idx}]");
        match (got.2, exp.2) {
            (None, None) => {}
            (Some(a), Some(b)) => assert!((a - b).abs() < 1e-12, "Q1 amount[{idx}]"),
            _ => panic!("Q1 amount null mismatch at {idx}: got {:?}, exp {:?}", got.2, exp.2),
        }
        assert_eq!(got.3.as_deref(), exp.3, "Q1 status[{idx}]");
        assert_eq!(got.4.as_deref(), exp.4, "Q1 note[{idx}]");
    }

    // ------------------------------------------------------------------
    // 2. Ad-hoc SQL: JOIN + WHERE + ORDER BY
    // ------------------------------------------------------------------
    let q2_info = client
        .execute(
            "SELECT o.order_id, c.name, c.region, o.amount FROM orders o JOIN customers c ON o.customer_id = c.customer_id WHERE o.status = 'paid' ORDER BY o.order_id ASC".to_string(),
            None,
        )
        .await?;
    let q2_batches = fetch_all_batches(&mut client, q2_info).await?;
    let mut q2_rows = Vec::new();
    for b in &q2_batches {
        let oid = b.column(0).as_any().downcast_ref::<Int64Array>().unwrap();
        let amt = b.column(3).as_any().downcast_ref::<Float64Array>().unwrap();
        for i in 0..b.num_rows() {
            q2_rows.push((
                oid.value(i),
                extract_str(b.column(1), i).unwrap(),
                extract_str(b.column(2), i),
                amt.value(i),
            ));
        }
    }
    assert_eq!(q2_rows.len(), 4, "Q2 JOIN row count");
    assert_eq!(q2_rows[0], (101, "Alice".to_string(), Some("west".to_string()), 120.5));
    assert_eq!(q2_rows[1], (102, "Bob".to_string(), Some("east".to_string()), 45.0));
    assert_eq!(q2_rows[2], (103, "Alice".to_string(), Some("west".to_string()), 80.25));
    assert_eq!(q2_rows[3], (105, "Dave".to_string(), Some("west".to_string()), 250.0));

    // ------------------------------------------------------------------
    // 3. Ad-hoc SQL: JOIN + GROUP BY + SUM/COUNT + ORDER BY
    // ------------------------------------------------------------------
    let q3_info = client
        .execute(
            "SELECT c.name, COUNT(*) AS order_cnt, SUM(o.amount) AS total_amount FROM orders o JOIN customers c ON o.customer_id = c.customer_id WHERE o.status = 'paid' GROUP BY c.name ORDER BY total_amount DESC".to_string(),
            None,
        )
        .await?;
    let q3_batches = fetch_all_batches(&mut client, q3_info).await?;
    let mut q3_rows = Vec::new();
    for b in &q3_batches {
        let cnt = b.column(1).as_any().downcast_ref::<Int64Array>().unwrap();
        let tot = b.column(2).as_any().downcast_ref::<Float64Array>().unwrap();
        for i in 0..b.num_rows() {
            q3_rows.push((extract_str(b.column(0), i).unwrap(), cnt.value(i), tot.value(i)));
        }
    }
    assert_eq!(q3_rows.len(), 3, "Q3 GROUP BY row count");
    assert_eq!(q3_rows[0].0, "Dave");
    assert_eq!(q3_rows[0].1, 1);
    assert!((q3_rows[0].2 - 250.0).abs() < 1e-12);
    assert_eq!(q3_rows[1].0, "Alice");
    assert_eq!(q3_rows[1].1, 2);
    assert!((q3_rows[1].2 - 200.75).abs() < 1e-12);
    assert_eq!(q3_rows[2].0, "Bob");
    assert_eq!(q3_rows[2].1, 1);
    assert!((q3_rows[2].2 - 45.0).abs() < 1e-12);

    // ------------------------------------------------------------------
    // 4. Prepared Statement: prepare -> schema check -> execute (2x) + do_get -> close
    // ------------------------------------------------------------------
    let mut prep = client
        .prepare(
            "SELECT customer_id, name, region, vip FROM customers WHERE customer_id <= 3 ORDER BY customer_id ASC".to_string(),
            None,
        )
        .await?;
    {
        let ds_schema = prep.dataset_schema()?;
        assert_eq!(
            ds_schema
                .fields()
                .iter()
                .map(|f| f.name().as_str())
                .collect::<Vec<_>>(),
            vec!["customer_id", "name", "region", "vip"]
        );
        assert_eq!(ds_schema.field(0).data_type(), &DataType::Int64);
        assert_eq!(ds_schema.field(3).data_type(), &DataType::Boolean);
    }

    for run in 0..2 {
        let p_info = prep.execute().await?;
        let p_batches = fetch_all_batches(&mut client, p_info).await?;
        let mut p_rows = Vec::new();
        for b in &p_batches {
            let cid = b.column(0).as_any().downcast_ref::<Int64Array>().unwrap();
            let vip = b.column(3).as_any().downcast_ref::<BooleanArray>().unwrap();
            for i in 0..b.num_rows() {
                p_rows.push((
                    cid.value(i),
                    extract_str(b.column(1), i).unwrap(),
                    extract_str(b.column(2), i),
                    if vip.is_null(i) { None } else { Some(vip.value(i)) },
                ));
            }
        }
        assert_eq!(p_rows.len(), 3, "Prepared run {run} row count");
        assert_eq!(p_rows[0], (1, "Alice".to_string(), Some("west".to_string()), Some(true)));
        assert_eq!(p_rows[1], (2, "Bob".to_string(), Some("east".to_string()), Some(false)));
        assert_eq!(
            p_rows[2],
            (3, "Carol_long_customer_name".to_string(), None, Some(true))
        );
    }
    prep.close().await?;

    // 4b. Parameterized prepared statement ($1, $2) via set_parameters + execute
    let mut param_prep = client
        .prepare(
            "SELECT order_id, amount FROM orders WHERE customer_id = $1 AND amount >= $2 ORDER BY order_id ASC".to_string(),
            None,
        )
        .await?;
    let param_schema = Arc::new(Schema::new(vec![
        Field::new("$1", DataType::Int64, false),
        Field::new("$2", DataType::Float64, false),
    ]));
    let param_batch = RecordBatch::try_new(
        param_schema,
        vec![
            Arc::new(Int64Array::from(vec![1i64])) as ArrayRef,
            Arc::new(Float64Array::from(vec![50.0f64])) as ArrayRef,
        ],
    )?;
    param_prep.set_parameters(param_batch)?;
    let pp_info = param_prep.execute().await?;
    let pp_batches = fetch_all_batches(&mut client, pp_info).await?;
    let mut pp_rows = Vec::new();
    for b in &pp_batches {
        let oid = b.column(0).as_any().downcast_ref::<Int64Array>().unwrap();
        let amt = b.column(1).as_any().downcast_ref::<Float64Array>().unwrap();
        for i in 0..b.num_rows() {
            pp_rows.push((oid.value(i), amt.value(i)));
        }
    }
    assert_eq!(pp_rows, vec![(101, 120.5), (103, 80.25)], "Parameterized prepared rows");
    param_prep.close().await?;

    // ------------------------------------------------------------------
    // 5. Metadata RPCs: get_catalogs, get_db_schemas, get_tables, get_sql_info
    // ------------------------------------------------------------------

    // 5a. get_catalogs
    let cat_info = client.get_catalogs().await?;
    let cat_batches = fetch_all_batches(&mut client, cat_info).await?;
    let mut catalogs = Vec::new();
    for b in &cat_batches {
        for i in 0..b.num_rows() {
            catalogs.push(extract_str(b.column(0), i).unwrap());
        }
    }
    assert_eq!(catalogs, vec!["querious".to_string()], "get_catalogs");

    // 5b. get_db_schemas
    let sch_info = client
        .get_db_schemas(CommandGetDbSchemas {
            catalog: None,
            db_schema_filter_pattern: None,
        })
        .await?;
    let sch_batches = fetch_all_batches(&mut client, sch_info).await?;
    let mut schemas = Vec::new();
    for b in &sch_batches {
        for i in 0..b.num_rows() {
            schemas.push((
                extract_str(b.column(0), i).unwrap_or_default(),
                extract_str(b.column(1), i).unwrap(),
            ));
        }
    }
    assert!(
        schemas.contains(&("querious".to_string(), "public".to_string())),
        "get_db_schemas missing querious.public: {schemas:?}"
    );

    // 5c. get_tables (with include_schema = true -> verify embedded IPC schemas too!)
    let tbl_info = client
        .get_tables(CommandGetTables {
            catalog: None,
            db_schema_filter_pattern: None,
            table_name_filter_pattern: None,
            table_types: vec![],
            include_schema: true,
        })
        .await?;
    let tbl_batches = fetch_all_batches(&mut client, tbl_info).await?;
    let mut tables: HashMap<String, (String, String, String, Vec<String>)> = HashMap::new();
    for b in &tbl_batches {
        for i in 0..b.num_rows() {
            let cat = extract_str(b.column(0), i).unwrap_or_default();
            let db_sch = extract_str(b.column(1), i).unwrap_or_default();
            let tname = extract_str(b.column(2), i).unwrap();
            let ttype = extract_str(b.column(3), i).unwrap();
            let raw_schema = extract_bin(b.column(4), i).expect("table_schema present");
            let decoded_schema = Schema::try_from(IpcMessage(raw_schema.into()))?;
            let cols: Vec<String> = decoded_schema
                .fields()
                .iter()
                .map(|f| f.name().clone())
                .collect();
            tables.insert(tname, (cat, db_sch, ttype, cols));
        }
    }
    assert_eq!(tables.len(), 2, "get_tables count: {tables:?}");
    let cust_meta = tables.get("customers").expect("customers in get_tables");
    assert_eq!(cust_meta.0, "querious");
    assert_eq!(cust_meta.1, "public");
    assert_eq!(cust_meta.2, "TABLE");
    assert_eq!(cust_meta.3, vec!["customer_id", "name", "region", "vip"]);

    let ord_meta = tables.get("orders").expect("orders in get_tables");
    assert_eq!(ord_meta.0, "querious");
    assert_eq!(ord_meta.1, "public");
    assert_eq!(ord_meta.2, "TABLE");
    assert_eq!(
        ord_meta.3,
        vec!["order_id", "customer_id", "amount", "status", "note"]
    );

    // 5d. get_sql_info
    let sql_info_fi = client
        .get_sql_info(vec![
            SqlInfo::FlightSqlServerName,
            SqlInfo::FlightSqlServerVersion,
            SqlInfo::FlightSqlServerSql,
        ])
        .await?;
    let sql_info_batches = fetch_all_batches(&mut client, sql_info_fi).await?;
    let mut info_map: HashMap<u32, String> = HashMap::new();
    for b in &sql_info_batches {
        let id_col = b.column(0).as_any().downcast_ref::<UInt32Array>().unwrap();
        for i in 0..b.num_rows() {
            let id = id_col.value(i);
            let val = extract_str(b.column(1), i).unwrap();
            info_map.insert(id, val);
        }
    }
    assert_eq!(
        info_map.get(&(SqlInfo::FlightSqlServerName as u32)).map(String::as_str),
        Some("Querious"),
        "FlightSqlServerName"
    );
    assert!(
        info_map.contains_key(&(SqlInfo::FlightSqlServerVersion as u32)),
        "FlightSqlServerVersion present"
    );
    assert_eq!(
        info_map.get(&(SqlInfo::FlightSqlServerSql as u32)).map(String::as_str),
        Some("true"),
        "FlightSqlServerSql"
    );

    println!("RUST_FLIGHT_SQL_OK");
    Ok(())
}
