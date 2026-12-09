"""B08 test-only adapter: no sockets, credentials, Supabase SDK or Storage API.
An in-memory set models remote side effects, including a lost response.
Committed PostgreSQL simulation attempts are separate from that model.
"""
import json
import sys
import time
import uuid
import psycopg
from h10_2_concurrency import connection, one, check, setup


class MemoryStorage:
    def __init__(self, path):
        self.objects = {path}
        self.calls = 0

    def remove(self, path, fault):
        self.calls += 1
        if fault == "TIMEOUT":
            time.sleep(.025)
            raise TimeoutError("injected timeout")
        if fault == "NETWORK":
            raise ConnectionError("injected disconnect")
        self.objects.discard(path)
        if fault == "LOST_RESPONSE":
            raise EOFError("injected response loss after simulated removal")
        if fault != "SUCCESS":
            raise ValueError("invalid fixture fault")


def fixture(conn):
    # Historical fixture: already retired 49 hours ago; no real drain assertion.
    # Do not alter a real grace deadline to accelerate a test.
    p, claims = setup(conn)
    u = uuid.UUID(json.loads(claims)["sub"])
    path = f"products/{p}/{uuid.uuid4()}.jpg"
    image, parent = uuid.uuid4(), uuid.uuid4()
    with conn.transaction():
        conn.execute("""insert into private.media_keys(storage_path,product_id,gate,
            closed_at,cleanup_after,simulated_drain_at)
            values(%s,%s,'CLOSED',now()-interval '49 hours',
             now()-interval '25 hours',now()-interval '49 hours')""",(path,p))
        conn.execute("insert into storage.objects(bucket_id,name) values('catalog-media',%s)",(path,))
        conn.execute("""insert into private.media_operations(id,principal_key,actor_id,idempotency_key,
           request_hash,operation_type,status,product_id,image_id,target_path,completed_at)
           values(%s,%s,%s,%s,%s,'unlink','UNLINKED',%s,%s,%s,now()-interval '49 hours')""",
           (parent,"human:"+str(u),u,uuid.uuid4(),"a"*64,p,image,path))
        child = one(conn,"""insert into private.media_operations(principal_key,actor_id,idempotency_key,
          request_hash,operation_type,status,product_id,image_id,target_path,parent_operation_id,cleanup_after)
          select %s,%s,%s,%s,'cleanup','RETIRED',%s,%s,%s,%s,cleanup_after
          from private.media_keys where storage_path=%s returning id""",
          ("cleanup:"+str(parent),u,parent,"b"*64,p,image,path,parent,path))[0]
        one(conn,"select id from private.h103_quarantine(%s)",(child,))
    return child,path


def begin(conn, child, worker):
    return one(conn,"select lease_version,state_version from private.h103_sim_begin(%s,%s)",(child,worker))


def state(conn, child):
    return one(conn,"select status::text,lease_owner,lease_version,state_version,last_error_code from private.media_operations where id=%s",(child,))


def gate(conn,path):
    return one(conn,"select gate,gate_version,closed_at,cleanup_after from private.media_keys where storage_path=%s",(path,))


def events(conn,child):
    return one(conn,"select count(*) from private.media_operation_events where operation_id=%s",(child,))[0]


def reject(action,code):
    try:
        action()
    except psycopg.Error as exc:
        check(exc.sqlstate==code,f"Expected {code}, got {exc.sqlstate}")
    else:
        raise AssertionError(f"Expected rejection {code}")


def finish(conn,child,worker,lease,outcome):
    return one(conn,"select status::text,last_error_code from private.h103_sim_finish(%s,%s,%s,%s,%s)",
               (child,worker,*lease,outcome))


def assert_preserved(conn,child,path,before_gate):
    check(gate(conn,path)==before_gate,"Barrier or grace changed")
    check(one(conn,"select count(*) from storage.objects where bucket_id='catalog-media' and name=%s",(path,))[0]==1,"Storage fixture mutated")
    check(one(conn,"select count(*) from public.product_images where storage_path=%s",(path,))[0]==0,"Reference reappeared")
    check(state(conn,child)[0]!="DELETED","Actual deletion falsely recorded")


def run():
    with connection() as c:
        for fault,code in (("TIMEOUT","SIM_TIMEOUT"),("NETWORK","SIM_NETWORK"),
                           ("LOST_RESPONSE","SIM_LOST_RESPONSE"),("SUCCESS","SIM_SUCCESS_NO_DELETE")):
            child,path=fixture(c)
            before_gate=gate(c,path)
            adapter=MemoryStorage(path)
            worker=uuid.uuid4()
            lease=begin(c,child,worker)  # committed before fake external call
            initial_events=events(c,child)
            reject(lambda:begin(c,child,uuid.uuid4()),"PZ012")
            reject(lambda:finish(c,child,worker,(lease[0],lease[1]-1),fault),"PZ010")
            check(events(c,child)==initial_events,"Rejected attempt emitted committed transition")
            try:
                adapter.remove(path,fault)
            except TimeoutError:
                outcome="TIMEOUT"
            except ConnectionError:
                outcome="NETWORK"
            except EOFError:
                outcome="LOST_RESPONSE"
            else:
                outcome="SUCCESS"
            check(outcome==fault and adapter.calls==1,"Fault injection mismatch")
            expected="QUARANTINED" if fault=="SUCCESS" else "REVIEW_REQUIRED"
            check(finish(c,child,worker,lease,outcome)==(expected,code),"Unexpected outcome")
            check((path in adapter.objects)==(fault in ("TIMEOUT","NETWORK")),"Fake remote state mismatch")
            check(events(c,child)==initial_events+1,"Missing outcome event")
            check(one(c,"select count(*) from private.media_operation_events where operation_id=%s and new_status=%s and reason_code=%s",(child,expected,code))[0]==1,"Outcome not audited")
            reject(lambda:begin(c,child,worker),"PZ012")
            reject(lambda:finish(c,child,worker,lease,outcome),"PZ010")
            assert_preserved(c,child,path,before_gate)
            print(f"B08 {fault} PASS (simulation only)")
        child,path=fixture(c)
        worker=uuid.uuid4()
        lease=begin(c,child,worker)
        # Shorten only test lease, not grace. Simulates crash with committed attempt.
        lease=one(c,"""update private.media_operations set lease_expires_at=clock_timestamp()-interval '1 second',
          state_version=state_version+1 where id=%s returning lease_version,state_version""",(child,))
        before=state(c,child)
        count=events(c,child)
        reject(lambda:finish(c,child,worker,lease,"SUCCESS"),"PZ010")
        check(state(c,child)==before and events(c,child)==count,"Expired worker mutated state")
        print("B08 EXPIRED_WORKER PASS; leaving expired attempt for restart recovery")


def after_restart():
    with connection() as c:
        rows=c.execute("""select id,target_path from private.media_operations where operation_type='cleanup'
          and status='REVIEW_REQUIRED' and last_error_code in ('SIM_TIMEOUT','SIM_NETWORK','SIM_LOST_RESPONSE')""").fetchall()
        check(len(rows)==3,"Ambiguous outcomes not preserved")
        for child,path in rows:
            assert_preserved(c,child,path,gate(c,path))
            check(state(c,child)[1] is None,"Review lease remains")
        pending=c.execute("""select id,target_path from private.media_operations where operation_type='cleanup'
          and status='QUARANTINED' and lease_expires_at<=clock_timestamp()""").fetchall()
        check(len(pending)==1,"Missing expired crash fixture")
        for child,path in pending:
            before_gate=gate(c,path)
            before=state(c,child)
            count=events(c,child)
            result=one(c,"select status::text,last_error_code from private.h103_sim_expire(%s)",(child,))
            check(result==("REVIEW_REQUIRED","LEASE_EXPIRED"),"Expiry recovery mismatch")
            check(state(c,child)[2]==before[2]+1 and events(c,child)==count+1,"Recovery fence/audit mismatch")
            reject(lambda:begin(c,child,uuid.uuid4()),"PZ012")
            assert_preserved(c,child,path,before_gate)
        print("B08/B12 RESTART_AMBIGUITY_RECOVERY PASS (fixture only)")


if __name__=="__main__":
    if sys.argv[1:]==["--after-restart"]:
        after_restart()
    elif not sys.argv[1:]:
        run()
    else:
        raise SystemExit("Unknown arguments")
