// Pipe to a disposable local PostgreSQL database with ON_ERROR_STOP=1.
import {readFileSync} from "node:fs"
const read=path=>readFileSync(new URL(path,import.meta.url),"utf8")
function isolate(s,fixture){
const body=(s.slice(s.indexOf("create table"),s.indexOf("alter table"))+
  s.slice(s.indexOf("create unique index"),s.indexOf("-- Guard only"))+
  s.slice(s.indexOf("create function"),s.indexOf("revoke execute")))
  .replaceAll("create table public.","create temp table ")
  .replaceAll("public.","pg_temp.")
  .replace("search_path=public,pg_temp","search_path=pg_temp,pg_catalog")
  .replaceAll("square_api(","pg_temp.mock_square(")
if(body.includes("public.")||body.includes("square_api("))throw Error("Unsafe fixture")
return fixture.replace("-- INSERT ISOLATED FUNCTION",()=>body)
}
console.log(isolate(read("../db/migrations/20270130_variable_weight.sql"),read("./variable-weight-fixture.sql")))
