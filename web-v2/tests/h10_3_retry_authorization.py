"""Test-only reviewed retry authorization. All operations remain REVIEW_REQUIRED.
No Storage I/O; fixture evidence IDs and JWT claims are not verified external evidence.
"""
import json
import sys
import uuid
import psycopg
from h10_2_concurrency import connection, one, check, race, setup
from h10_3_storage_sim import fixture, state, gate, events, reject
from h10_3_rejected_attempts import report


def admin(conn):
    _, claims=setup(conn)
    u=uuid.UUID(json.loads(claims)["sub"])
    conn.execute("update public.profiles set role='admin' where id=%s",(u,))
    return json.loads(claims)


def review(conn):
    child,path=fixture(conn)
    conn.execute("""update private.media_operations set status='REVIEW_REQUIRED',
      last_error_code='FIXTURE_REVIEW',state_version=state_version+1 where id=%s""",(child,))
    return child,path


def claims_for(conn,claims):
    one(conn,"select set_config('request.jwt.claims',%s,true)",(json.dumps(claims),))


def authorize(conn,child,aid,lease,version,evidence,claims):
    claims_for(conn,claims)
    return one(conn,"""select retry_authorization_id,retry_authorized_by,retry_expires_at,state_version
       from private.h103_authorize_retry(%s,%s,%s,%s,'MANUAL_REVIEW',%s)""",
       (child,aid,lease,version,evidence))


def consume(conn,child,aid,lease,version,claims):
    claims_for(conn,claims)
    return one(conn,"select retry_consumed_at,state_version from private.h103_consume_retry(%s,%s,%s,%s)",
               (child,aid,lease,version))


def wrapped(conn,fn):
    with conn.transaction():
        return fn()


def snapshot(conn,child,path):
    return (one(conn,"select to_jsonb(m) from private.media_operations m where id=%s",(child,))[0],
            gate(conn,path),events(conn,child))


def run():
    with connection() as a, connection() as b, connection() as c:
        valid=admin(c)
        child,path=review(c)
        before=snapshot(c,child,path)
        _,_,lease,version,_=state(c,child)
        aid,evidence=uuid.uuid4(),uuid.uuid4()
        def attempt(claims=valid,fence=lease,rev=version,op=child,auth=aid,ev=evidence):
            return wrapped(a,lambda:authorize(a,op,auth,fence,rev,ev,claims))
        # A02–A05: real SQL fixture role, session and profile checks.
        _,editor=setup(c)
        reject(lambda:attempt(json.loads(editor)),"42501")
        print("A02 PASS: editor forbidden")
        reject(lambda:attempt({**valid,"aal":"aal1"}),"42501")
        print("A03 PASS: AAL1 forbidden")
        sid=uuid.UUID(valid["session_id"])
        c.execute("update auth.sessions set not_after=clock_timestamp()-interval '1 second' where id=%s",(sid,))
        reject(attempt,"42501")
        c.execute("update auth.sessions set not_after=null where id=%s",(sid,))
        reject(lambda:attempt({**valid,"session_id":str(uuid.uuid4())}),"42501")
        print("A04 PASS: expired and absent session")
        u=uuid.UUID(valid["sub"])
        c.execute("update public.profiles set is_active=false where id=%s",(u,))
        reject(attempt,"42501")
        c.execute("update public.profiles set is_active=true where id=%s",(u,))
        print("A05 PASS: inactive admin")
        reject(lambda:attempt(fence=lease+1),"PZ010")
        reject(lambda:attempt(rev=version+1),"PZ010")
        check(snapshot(c,child,path)==before,"Rejected authorization mutated review")
        print("A06 PASS: stale fence")
        print("A07 PASS: stale state")
        # A14 transaction rollback removes both authorization and event.
        try:
            with a.transaction():
                authorize(a,child,aid,lease,version,evidence,valid)
                raise RuntimeError("forced fixture rollback")
        except RuntimeError:
            pass
        check(snapshot(c,child,path)==before,"A14 partial commit")
        print("A14 PASS: authorization/event rollback")
        result=attempt()
        check(result[0]==aid and result[1]==u and result[3]==version+1,"A01 result")
        check(gate(c,path)==before[1] and state(c,child)[0]=="REVIEW_REQUIRED","A01 changed barrier/review")
        check(one(c,"""select count(*) from private.media_operation_events where operation_id=%s
          and event_kind='RETRY_AUTHORIZED' and retry_authorization_id=%s and retry_authorized_by=%s
          and retry_evidence_id=%s and retry_expected_lease=%s and retry_expected_state=%s""",
          (child,aid,u,evidence,lease,version))[0]==1,"A01 missing audit")
        print("A01 PASS: explicit fixture authorization")
        check(attempt()==result and events(c,child)==before[2]+1,"A12 duplicate audit")
        reject(lambda:attempt(ev=uuid.uuid4()),"PZ010")
        print("A12 PASS: exact replay only")
        other,otherpath=review(c)
        _,_,of,ov,_=state(c,other)
        reject(lambda:attempt(op=other,fence=of,rev=ov),"PZ012")
        consumed=wrapped(a,lambda:consume(a,child,aid,lease,result[3],valid))
        check(consumed[0] is not None and consumed[1]==version+2,"A13 consume")
        reject(lambda:wrapped(a,lambda:consume(a,child,aid,lease,consumed[1],valid)),"PZ010")
        reject(attempt,"PZ010")
        check(one(c,"select count(*) from private.media_operation_events where operation_id=%s and event_kind='REVERIFYING' and retry_consumed_at is not null",(child,))[0]==1,"A13 audit")
        print("A13 PARTIAL PASS: consumption and cross-operation reuse; expiration fixture below")
        # A11 independent connections race with different authorization IDs.
        contender1,contender2=uuid.uuid4(),uuid.uuid4()
        ev=uuid.uuid4()
        first,second=race(a,b,c,lambda x:authorize(x,other,contender1,of,ov,ev,valid),
                          lambda x:authorize(x,other,contender2,of,ov,ev,valid))
        check(first[0]==contender1 and second[0]=="PZ010","A11 race")
        check(one(c,"select count(*) from private.media_operation_events where operation_id=%s and event_kind='RETRY_AUTHORIZED'",(other,))[0]==1,"A11 duplicate event")
        print("A11 PASS: one concurrent authorization")
        # A13 expired authorization: fixture-only backdated fields in rollback.
        try:
            with c.transaction():
                c.execute("alter table private.media_operations disable trigger media_intent_guard")
                c.execute("""update private.media_operations set retry_authorized_at=statement_timestamp()-interval '20 minutes',
                   retry_expires_at=statement_timestamp()-interval '10 minutes',state_version=state_version+1 where id=%s""",(other,))
                c.execute("alter table private.media_operations enable trigger media_intent_guard")
                claims_for(c,valid)
                _,_,f,v,_=state(c,other)
                reject(lambda:wrapped(c,lambda:consume(c,other,contender1,f,v,valid)),"PZ010")
                raise RuntimeError("rollback expiration fixture")
        except RuntimeError:
            pass
        print("A13 EXPIRY PASS")
        # A16: actual transition remains blocked even for the owner.
        reject(lambda:c.execute("update private.media_operations set status='DELETING',state_version=state_version+1 where id=%s",(child,)),"PZ011")
        check(one(c,"select count(*) from storage.objects where bucket_id='catalog-media' and name=%s",(path,))[0]==1,"A16 metadata changed")
        check(state(c,child)[0]=="REVIEW_REQUIRED" and gate(c,path)[0]=="CLOSED","A16 review reopened")
        for role in ("anon","authenticated","service_role","timeless_h102_worker","timeless_h103_reject_reporter"):
            check(not one(c,"select has_function_privilege(%s,'private.h103_authorize_retry(uuid,uuid,bigint,bigint,text,uuid)','EXECUTE')",(role,))[0],"Unexpected runtime grant")
        print("A16 PASS: no actual deletion or runtime grant")


def after_restart():
    with connection() as c:
        rows=c.execute("""select id,target_path,retry_consumed_at from private.media_operations
           where retry_authorization_id is not null""").fetchall()
        check(len(rows)==2 and sum(row[2] is not None for row in rows)==1,"A15 durable grants missing")
        for child,path,_ in rows:
            check(state(c,child)[0]=="REVIEW_REQUIRED" and gate(c,path)[0]=="CLOSED","A15 review reopened")
        print("A15 PASS: authorization and consumption persisted (snapshots compared in CI)")


if __name__=="__main__":
    if sys.argv[1:]==["--after-restart"]:
        after_restart()
    elif not sys.argv[1:]:
        run()
    else:
        raise SystemExit("Unknown arguments")
