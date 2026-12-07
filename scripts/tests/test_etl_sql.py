"""Run source cleaning SQL against an ephemeral PostgreSQL-compatible database."""
import os
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PGLITE = os.environ.get('PGLITE_MODULE')


@unittest.skipUnless(PGLITE, 'PGlite is not installed in the temporary test cache')
class EtlSqlTests(unittest.TestCase):
    def test_cleaning_replay_overlap_malformed_values_and_normalization(self):
        runner = r'''
const {PGlite}=await import(process.env.PGLITE_MODULE);
import {readFileSync,readdirSync} from 'node:fs';
const db=new PGlite();
for(const f of readdirSync('sql/migrations').filter(x=>x.endsWith('.sql')).sort()) await db.exec(readFileSync('sql/migrations/'+f,'utf8'));
await db.exec("insert into etl.etl_batch(run_id,status) values ('a','succeeded'),('b','succeeded')");
const a=(await db.query("select batch_id from etl.etl_batch where run_id='a'")).rows[0].batch_id;
const b=(await db.query("select batch_id from etl.etl_batch where run_id='b'")).rows[0].batch_id;
await db.query("insert into stage.gym_workout_raw(batch_id,run_id,source_file,content_hash,age,gender,weight_kg,height_m,max_bpm,avg_bpm,resting_bpm,session_duration_hours,calories_burned,workout_type,experience_level,bmi) values ($1,'a','g','1','28','Female','78','1.8','180','140','60','1','-10','HIIT','2','24'),($1,'a','g','2','bad','Female','78','1.8','180','140','60','1','500','HIIT','2','24')",[a]);
await db.query("insert into stage.fitbit_daily_activity_raw(batch_id,run_id,source_period,source_file,content_hash,id,activity_date,total_steps,total_distance,very_active_minutes,fairly_active_minutes,lightly_active_minutes,sedentary_minutes,calories) values ($1,'a','period2','f','2','u','4/12/2016','100','2','20','1','30','900','200'),($2,'b','period1','f','1','u','4/12/2016','500','5','50','2','40','800','300'),($1,'a','period2','f','bad','u2','4/12/2016','-5','0','0','0','0','0','10')",[a,b]);
await db.query("insert into stage.exercise_catalog_raw(batch_id,run_id,source_file,content_hash,source_row_id,title,type,body_part,equipment,level,rating) values ($1,'a','e','1','1','Barbell Squat','Strength','Legs','Barbell','Intermediate','9.1'),($1,'a','e','2','2',' barbell   squat ','Strength','Legs','Barbell','Intermediate','9.1'),($1,'a','e','3','3','','Strength','Legs','Barbell','Intermediate','9.1')",[a]);
for(const file of ['J06_gym_to_raw.sql','J07_fitbit_to_raw.sql','J08_exercise_to_raw.sql']) {let sql=readFileSync('sql/etl/'+file,'utf8').replaceAll('$'+'{BATCH_ID}',String(a)); await db.exec(sql);}
for(const file of ['J06_gym_to_raw.sql','J07_fitbit_to_raw.sql','J08_exercise_to_raw.sql']) {let sql=readFileSync('sql/etl/'+file,'utf8').replaceAll('$'+'{BATCH_ID}',String(a)); await db.exec(sql);}
await db.exec(readFileSync('sql/etl/J07_fitbit_to_raw.sql','utf8').replaceAll('$'+'{BATCH_ID}',String(b)));
const page = readFileSync('data/samples/food_api_page2.json','utf8');
await db.query("insert into etl.food_response_documents values ('mongo-fixture',$1,'request',2,200,'Poultry',$2,now())",[a,page]);
const foodSql=readFileSync('sql/etl/J05_food_to_raw.sql','utf8').replaceAll('$'+'{BATCH_ID}',String(a));
await db.exec(foodSql); await db.exec(foodSql);
const nutrition=(await db.query("select nutrient_amount,mongo_doc_id from raw.food_nutrition where nutrient_name='Fiber'")).rows;
if(nutrition.length!==1||nutrition[0].nutrient_amount!==null||nutrition[0].mongo_doc_id!=='mongo-fixture') throw Error('Missing nutrient lineage');
let row=(await db.query('select source_period,total_steps,total_distance,very_active_minutes,calories from raw.fitbit_daily_activity')).rows[0];
if(row.source_period!=='period2'||row.total_steps!==100||row.total_distance!=='2.000'||row.very_active_minutes!==20) throw Error('Fitbit overlap selection failed: '+JSON.stringify(row));
if((await db.query('select count(*)::int n from raw.gym_workout_reject')).rows[0].n!==2) throw Error('Gym rejects are not replay safe');
if((await db.query('select count(*)::int n from raw.exercise_catalog')).rows[0].n!==1) throw Error('Exercise normalization failed');
if((await db.query("select count(*)::int n from raw.fitbit_reject where entity_name='exercise_catalog'")).rows[0].n!==1) throw Error('Blank catalog row was not quarantined');
console.log('ETL SQL integration checks passed'); await db.close();
'''
        env = dict(os.environ, PGLITE_MODULE=PGLITE)
        result = subprocess.run(['node', '--input-type=module', '-e', runner], cwd=ROOT, env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('ETL SQL integration checks passed', result.stdout)


if __name__ == '__main__':
    unittest.main()
