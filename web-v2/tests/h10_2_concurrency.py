"""H10.2 C01-C08, local disposable PostgreSQL only. Not application code.

Requires psycopg 3, a separately initialized disposable database named
h102_disposable_* with migrations 01-03 and the chosen draft committed.
The operator destroys that database after each run; fixture rows are immutable.
No Storage API, real image uploads, or production connections.
"""
import os
import time
import json
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager

import psycopg
from psycopg.conninfo import conninfo_to_dict

DSN = os.environ["H102_DISPOSABLE_DATABASE_URL"]
CONFIG = conninfo_to_dict(DSN)
if (CONFIG.get("host") not in ("127.0.0.1", "::1")
        or CONFIG.get("hostaddr", CONFIG.get("host")) != CONFIG.get("host")
        or not CONFIG.get("dbname", "").startswith("h102_disposable_")
        or CONFIG.get("service") or os.environ.get("PGSERVICE")
        or os.environ.get("H102_CONFIRM_DISPOSABLE") != CONFIG.get("dbname")):
    raise SystemExit("Refusing non-disposable or non-loopback target")
MODE = os.environ.get("H102_MODE", "full")
if MODE not in ("full", "baseline", "c02"):
    raise SystemExit("Unknown H102_MODE")
DIGEST = "a" * 64
W1, W2 = uuid.uuid4(), uuid.uuid4()


@contextmanager
def connection():
    with psycopg.connect(DSN, connect_timeout=5, autocommit=True) as conn:
        if conn.execute("select current_database()").fetchone()[0] != CONFIG["dbname"]:
            raise RuntimeError("Unexpected database")
        conn.execute("set statement_timeout='15s'")
        conn.execute("set lock_timeout='10s'")
        yield conn


def one(conn, sql, params=()):
    return conn.execute(sql, params).fetchone()


def check(value, message):
    if not value:
        raise AssertionError(message)


def setup(conn):
    u, s, token = uuid.uuid4(), uuid.uuid4(), uuid.uuid4().hex
    with conn.transaction():
        c = one(conn, "insert into public.categories(name,slug,is_active) values('H102 concurrency',%s,true) returning id", ("h102-"+token,))[0]
        p = one(conn, "insert into public.products(category_id,sku,name,slug,price_clp,status) values(%s,%s,'Fixture',%s,100,'draft') returning id",
                (c,"H102-"+token,"h102-"+token))[0]
        conn.execute("insert into auth.users(id,aud,role,email) values(%s,'authenticated','authenticated',%s)", (u,f"h102-{u}@example.invalid"))
        conn.execute("insert into auth.sessions(id,user_id,aal) values(%s,%s,'aal2')", (s,u))
        conn.execute("insert into public.profiles(id,display_name,role,is_active) values(%s,'Fixture','editor',true)", (u,))
    return p, json.dumps({"sub":str(u),"session_id":str(s),"aal":"aal2","role":"authenticated"})


def register(conn, p, claims, key, alt="Fixture"):
    # Fixture-only JWT context, never a substitute for verification in a real service.
    one(conn, "select set_config('request.jwt.claims',%s,true)", (claims,))
    return one(conn, "select id,target_path,image_id,request_hash from private.media_register(%s,'add',%s,null,null,%s,'image/jpeg',%s,0)",
               (key,p,DIGEST,alt))


def claim(conn, op, worker):
    return one(conn, "select lease_owner,lease_version,state_version from private.media_claim(%s,%s)", (op,worker))


def renew(conn, op, worker, fence, state):
    return one(conn, "select lease_owner,lease_version,state_version from private.media_renew(%s,%s,%s,%s)", (op,worker,fence,state))


def review(conn, op, worker, fence, state):
    return one(conn, "select status from private.media_mark_review(%s,%s,%s,%s)", (op,worker,fence,state))


def expire(conn, op):
    return one(conn, "select status from private.media_expire_to_review(%s)", (op,))


def blocked(observer, blocked_pid, blocker_pid):
    deadline = time.monotonic()+5
    while time.monotonic()<deadline:
        if one(observer,"select %s=any(pg_blocking_pids(%s))",(blocker_pid,blocked_pid))[0]:
            return
        time.sleep(.025)
    raise AssertionError("Harness did not observe expected lock; not a product verdict")


def race(a,b,observer,first,second,*,rollback=False,before_release=None):
    # A owns a real transaction; B executes independently, C confirms the wait.
    # Always release A before joining B, including on assertion failure.
    a.execute("begin")
    with ThreadPoolExecutor(max_workers=1) as pool:
        future=None
        try:
            first_result=first(a)
            def run_b():
                try:
                    with b.transaction():
                        return ("ok",second(b))
                except psycopg.Error as exc:
                    return (exc.sqlstate,exc.diag.message_primary)
            future=pool.submit(run_b)
            blocked(observer,b.info.backend_pid,a.info.backend_pid)
            if before_release:
                before_release(observer)
            a.execute("rollback" if rollback else "commit")
            return first_result,future.result(timeout=18)
        finally:
            if a.info.transaction_status != psycopg.pq.TransactionStatus.IDLE:
                a.execute("rollback")
            if future is not None and not future.done():
                # Server statement_timeout bounds the wait; context joins the worker.
                future.cancel()


def main():
    with connection() as a, connection() as b, connection() as c:
        p,claims=setup(c)
        def new():
            with c.transaction():
                return register(c,p,claims,uuid.uuid4())[0]

        op=new()
        l=claim(c,op,W1)
        # Owner-only test fixture: force a near expiration, preserving state_version.
        expiry,state=one(c,"update private.media_operations set lease_expires_at=clock_timestamp()+interval '3 seconds', state_version=state_version+1 where id=%s returning lease_expires_at,state_version",(op,))
        before_events = None if MODE == "baseline" else one(c,"select count(*) from private.media_operation_events where operation_id=%s",(op,))[0]
        def wait_expiry(obs):
            check(one(obs,"select clock_timestamp()<%s",(expiry,))[0],"C02 setup expired before observed lock")
            until=time.monotonic()+6
            while not one(obs,"select clock_timestamp()>=%s",(expiry,))[0]:
                check(time.monotonic()<until,"C02 observer timeout")
                time.sleep(.025)
        _, result=race(a,b,c,lambda x:one(x,"select id from private.media_operations where id=%s for update",(op,)),
                      lambda x:renew(x,op,W1,l[1],state),before_release=wait_expiry)
        if MODE == "baseline":
            check(result[0]=="ok","Baseline C02 did not reproduce; inspect rather than claim regression")
            check(one(c,"select state_version from private.media_operations where id=%s",(op,))[0]==state+1,"Baseline renewal not committed")
            print("C02 BASELINE_REPRODUCED: expired renewal accepted (expected defect)")
            return
        check(result[0]=="PZ010","C02 expired renewal accepted")
        check(one(c,"select lease_expires_at,state_version from private.media_operations where id=%s",(op,))==(expiry,state),"C02 unexpected mutation")
        check(one(c,"select count(*) from private.media_operation_events where operation_id=%s",(op,))[0]==before_events,"C02 unexpected event")
        print("C02 PASS: PZ010, state and event count unchanged")
        if MODE == "c02":
            return

        op=new()
        _, result=race(a,b,c,lambda x:claim(x,op,W1),lambda x:claim(x,op,W2))
        check(result[0]=="PZ010","C01 second claimant not rejected")
        check(one(c,"select lease_owner from private.media_operations where id=%s",(op,))[0]==W1,"C01 wrong owner")
        print("C01 PASS")

        op=new()
        l=claim(c,op,W1)
        _, result=race(a,b,c,lambda x:renew(x,op,W1,l[1],l[2]),lambda x:renew(x,op,W1,l[1],l[2]))
        check(result[0]=="PZ010","C03 stale state accepted")
        print("C03 PASS")

        op=new()
        l=claim(c,op,W1)
        _, result=race(a,b,c,lambda x:renew(x,op,W1,l[1],l[2]),lambda x:expire(x,op))
        check(result[0]=="PZ010","C04 active renewal overwritten")
        print("C04 PASS")

        op=new()
        _, result=race(a,b,c,lambda x:claim(x,op,W1),lambda x:claim(x,op,W2),rollback=True)
        check(result[0]=="ok" and result[1][0]==W2,"C05 rollback did not release claim")
        check(one(c,"select lease_owner,attempt_count from private.media_operations where id=%s",(op,))==(W2,1),"C05 partial mutation")
        print("C05 PASS")

        key=uuid.uuid4()
        first,result=race(a,b,c,lambda x:register(x,p,claims,key),lambda x:register(x,p,claims,key))
        check(result==("ok",first),"C06 idempotent race mismatch")
        print("C06 PASS")

        key=uuid.uuid4()
        _,result=race(a,b,c,lambda x:register(x,p,claims,key),lambda x:register(x,p,claims,key,"Changed"))
        check(result==("22023","Idempotency conflict"),"C07 expected exact conflict")
        print("C07 PASS")

        op=new()
        l=claim(c,op,W1)
        state=one(c,"update private.media_operations set lease_expires_at=clock_timestamp()-interval '1 second',state_version=state_version+1 where id=%s returning state_version",(op,))[0]
        try:
            review(c,op,W1,l[1],state)
        except psycopg.Error as exc:
            check(exc.sqlstate=="PZ010","C08 unexpected error")
        else:
            raise AssertionError("C08 expired worker accepted")
        check(expire(c,op)[0]=="REVIEW_REQUIRED","C08 expiry did not preserve ambiguity")
        print("C08 PASS")

    print("C01-C08 PASS (SQL concurrency only; no remote Storage or real MFA)")


if __name__=="__main__":
    main()
