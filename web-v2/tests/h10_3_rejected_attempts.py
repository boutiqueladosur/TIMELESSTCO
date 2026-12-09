"""R01-R10: disposable fixture only; rejected operation and report are separate
transactions and connections. No live service identities or credentials.
"""
import json
import sys
import uuid

import psycopg
from h10_2_concurrency import connection, one, check, race
from h10_3_storage_sim import fixture, begin, finish, state, gate, events, reject

REPORTER = "timeless_h103_reject_reporter"
EXECUTOR = "timeless_h103_reject_executor"
FN = "private.h103_record_rejection(uuid,text,text,uuid,uuid,bigint,bigint)"


def report(conn, correlation, code, action, op, worker, fence, version, fake_claims=None):
    with conn.transaction():
        conn.execute("set local role timeless_h103_reject_reporter")
        if fake_claims is not None:
            one(conn,"select set_config('request.jwt.claims',%s,true)",(fake_claims,))
        return one(conn,"select private.h103_record_rejection(%s,%s,%s,%s,%s,%s,%s)",
                   (correlation,code,action,op,worker,fence,version))[0]


def rejected_then_report(operation_conn, audit_conn, action, correlation, action_type, op, worker, fence, version):
    # Only expected controlled codes are reported by this trusted test wrapper.
    # Rollback finishes BEFORE opening the independent reporting transaction.
    try:
        with operation_conn.transaction():
            action()
    except psycopg.Error as exc:
        if exc.sqlstate not in ("PZ010","PZ012"):
            raise
        code=exc.sqlstate
    else:
        raise AssertionError("Expected rejected operation")
    check(operation_conn.info.transaction_status == psycopg.pq.TransactionStatus.IDLE,
          "Original transaction not closed")
    try:
        row=report(audit_conn,correlation,code,action_type,op,worker,fence,version)
    except psycopg.Error:
        # Return an explicit telemetry failure; never imply a successful write.
        # Production alert delivery and durable retry/outbox are not provided here.
        return {"error_code":code,"audit":"FAILED","correlation_id":correlation}
    return {"error_code":code,"audit":"RECORDED","id":row,"correlation_id":correlation}


def snapshot(conn,child,path):
    return (state(conn,child),gate(conn,path),events(conn,child),
            one(conn,"select count(*) from storage.objects where bucket_id='catalog-media' and name=%s",(path,))[0])


def run():
    with connection() as a, connection() as b, connection() as c:
        child,path=fixture(c)
        worker=uuid.uuid4()
        lease=begin(c,child,worker)
        before=snapshot(c,child,path)
        # R01/R02 actual SQL failures, not manually invented error codes.
        corr1,corr2=uuid.uuid4(),uuid.uuid4()
        first=rejected_then_report(a,b,lambda:finish(a,child,worker,(lease[0],lease[1]-1),"SUCCESS"),
            corr1,"SIM_FINISH",child,worker,lease[0],lease[1]-1)
        check(first["audit"]=="RECORDED" and first["error_code"]=="PZ010","R01 failed")
        second=rejected_then_report(a,b,lambda:begin(a,child,worker),
            corr2,"SIM_BEGIN",child,worker,None,None)
        check(second["audit"]=="RECORDED" and second["error_code"]=="PZ012","R02 failed")
        check(one(c,"select count(*) from private.media_rejected_attempts where correlation_id in (%s,%s)",(corr1,corr2))[0]==2,"Missing independent report")
        print("R01 PASS: PZ010 after rollback")
        print("R02 PASS: PZ012 after rollback")
        check(snapshot(c,child,path)==before,"R03 operation/gate/event changed")
        print("R03 PASS: no false committed transition")

        check(report(b,corr1,"PZ010","SIM_FINISH",child,worker,lease[0],lease[1]-1)==first["id"],"R04 replay mismatch")
        reject(lambda:report(b,corr1,"PZ010","SIM_FINISH",child,uuid.uuid4(),lease[0],lease[1]-1),"22023")
        check(one(c,"select count(*) from private.media_rejected_attempts where correlation_id=%s",(corr1,))[0]==1,"R04 duplicate")
        print("R04 PASS: exact replay and conflicting context")

        # R05 fake JWT cannot override operation provenance or DB role.
        fake=uuid.uuid4()
        corr=uuid.uuid4()
        ident=report(b,corr,"PZ012","LINK",child,None,None,None,
                     json.dumps({"sub":str(fake),"role":"super_admin","aal":"aal2"}))
        actor=one(c,"select actor_id from private.media_operations where id=%s",(child,))[0]
        row=one(c,"select operation_actor_id,storage_path,reporter_role::text,executor_role::text,connection_role::text from private.media_rejected_attempts where id=%s",(ident,))
        check(row==(actor,path,REPORTER,EXECUTOR,"postgres") and actor!=fake,"R05 forged attribution")
        unknown=report(b,uuid.uuid4(),"PZ012","LINK",uuid.uuid4(),None,None,None)
        check(one(c,"select operation_actor_id,storage_path from private.media_rejected_attempts where id=%s",(unknown,))==(None,None),"R05 invented provenance")
        reject(lambda:report(b,uuid.uuid4(),"INVALID","LINK",child,None,None,None),"22023")
        reject(lambda:report(b,uuid.uuid4(),"PZ012","bad\ntext",child,None,None,None),"22023")
        print("R05 PASS: DB-derived provenance; actual production caller binding pending")

        # R06 statement-level trigger blocks even owner ordinary DML.
        for sql in ("update private.media_rejected_attempts set error_code='PZ010'",
                    "delete from private.media_rejected_attempts",
                    "truncate private.media_rejected_attempts"):
            reject(lambda: c.execute(sql),"PZ011")
        check(one(c,"select count(*) from private.media_rejected_attempts where id=%s",(ident,))[0]==1,"R06 lost evidence")
        print("R06 PASS: immutable ledger")

        # R07 two transactions race on the same correlation key.
        key=uuid.uuid4()
        def concurrent_report(x):
            x.execute("set local role timeless_h103_reject_reporter")
            return one(x,"select private.h103_record_rejection(%s,'PZ012','LINK',%s,null,null,null)",(key,child))[0]
        result1,result2=race(a,b,c,concurrent_report,concurrent_report)
        check(result2==("ok",result1),"R07 concurrent replay mismatch")
        check(one(c,"select count(*) from private.media_rejected_attempts where correlation_id=%s",(key,))[0]==1,"R07 duplicate")
        print("R07 PASS: concurrent deduplication")

        # R09 simulate loss of audit connection, not outage of actual PostgreSQL.
        failed_corr=uuid.uuid4()
        with connection() as unavailable:
            unavailable.close()
            failure=rejected_then_report(a,unavailable,lambda:begin(a,child,worker),
                failed_corr,"SIM_BEGIN",child,worker,None,None)
        check(failure=={"error_code":"PZ012","audit":"FAILED","correlation_id":failed_corr},"R09 false audit claim")
        check(one(c,"select count(*) from private.media_rejected_attempts where correlation_id=%s",(failed_corr,))[0]==0,"R09 unexpected report")
        check(snapshot(c,child,path)==before,"R09 changed primary operation")
        # Explicit retry of telemetry, not the operation, once a connection is available.
        report(b,failed_corr,"PZ012","SIM_BEGIN",child,worker,None,None)
        print("R09 PASS: injected closed audit connection; failure signalled and report-only retry")

        # R10 verify role attributes, exact owner/config and ACLs.
        check(one(c,"""select p.prosecdef and r.rolname=%s and
           'search_path=pg_catalog, pg_temp'=any(p.proconfig)
           from pg_proc p join pg_roles r on r.oid=p.proowner where p.oid=%s::regprocedure""",(EXECUTOR,FN))[0],"R10 function ownership")
        check(one(c,"select count(*) from pg_roles where rolname in (%s,%s) and not (rolcanlogin or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication)",(REPORTER,EXECUTOR))[0]==2,"R10 role attributes")
        check(not one(c,"select pg_has_role(%s,%s,'MEMBER')",(REPORTER,EXECUTOR))[0],"R10 executor membership")
        for role in ("anon","authenticated","service_role","timeless_h102_request","timeless_h102_worker","timeless_h102_executor",REPORTER):
            check(not one(c,"select has_any_column_privilege(%s,'private.media_rejected_attempts','SELECT,INSERT,UPDATE,REFERENCES') or has_table_privilege(%s,'private.media_rejected_attempts','DELETE,TRUNCATE,TRIGGER')",(role,role))[0],f"R10 table ACL {role}")
            check(one(c,"select has_function_privilege(%s,%s,'EXECUTE')",(role,FN))[0]==(role==REPORTER),f"R10 execute ACL {role}")
        check(not one(c,"select has_table_privilege(%s,'private.media_rejected_attempts','UPDATE,DELETE,TRUNCATE')",(EXECUTOR,))[0],"R10 executor can mutate ledger")
        check(not one(c,"select has_any_column_privilege(%s,'private.media_operations','INSERT,UPDATE') or has_table_privilege(%s,'private.media_operations','DELETE,TRUNCATE')",(EXECUTOR,EXECUTOR))[0],"R10 executor can mutate operation")
        def direct_read():
            with b.transaction():
                b.execute("set local role timeless_h103_reject_reporter")
                b.execute("select * from private.media_rejected_attempts")
        reject(direct_read,"42501")
        def unauthorized():
            with b.transaction():
                b.execute("set local role authenticated")
                one(b,"select private.h103_record_rejection(%s,'PZ012','LINK',%s,null,null,null)",(uuid.uuid4(),child))
        reject(unauthorized,"42501")
        check(one(c,"select relrowsecurity from pg_class where oid='private.media_rejected_attempts'::regclass")[0],"R10 RLS")
        check(one(c,"select count(*) from pg_tables where schemaname='public'")[0]==10,"Public schema changed")
        print("R10 PASS: restricted SQL roles and ACL")


def after_restart():
    with connection() as c:
        count=one(c,"select count(*) from private.media_rejected_attempts")[0]
        check(count==6,"R08 wrong durable rejection count")
        check(one(c,"select count(*) from private.media_rejected_attempts where reporter_role='timeless_h103_reject_reporter' and executor_role='timeless_h103_reject_executor'")[0]==count,"R08 role evidence lost")
        print("R08 PASS: rejection ledger survives restart (full snapshot compared by CI)")


if __name__=="__main__":
    if sys.argv[1:]==["--after-restart"]:
        after_restart()
    elif not sys.argv[1:]:
        run()
    else:
        raise SystemExit("Unknown arguments")
