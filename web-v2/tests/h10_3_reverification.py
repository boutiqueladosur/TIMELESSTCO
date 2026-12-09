"""H10.3 V01-V08 simulated reverification, only disposable PostgreSQL.
No external attestation or Storage call; no live application permissions."""
import sys
import uuid
import psycopg
from h10_2_concurrency import connection, one, check, race
from h10_3_storage_sim import state, gate, events, reject, begin
from h10_3_retry_authorization import admin, review, authorize, consume, wrapped, snapshot, claims_for
from h10_3_rejected_attempts import report


def prepared(c,claims,consumed=True):
    child,path=review(c)
    _,_,f,v,_=state(c,child)
    aid,evidence=uuid.uuid4(),uuid.uuid4()
    a=wrapped(c,lambda:authorize(c,child,aid,f,v,evidence,claims))
    version=a[3]
    if consumed:
        version=wrapped(c,lambda:consume(c,child,aid,f,version,claims))[1]
    return child,path,aid,f,version,evidence


def complete(c,item,claims,outcome="SIM_CONFIRMED",version=None,evidence=None):
    child,path,aid,f,v,ev=item
    claims_for(c,claims)
    return one(c,"""select status::text,retry_result,retry_finished_at,cleanup_after,state_version,retry_result_gate_version
     from private.h103_complete_reverification(%s,%s,%s,%s,%s,%s)""",
     (child,aid,f,v if version is None else version,ev if evidence is None else evidence,outcome))


def run():
    with connection() as a, connection() as b, connection() as c:
        claims=admin(c)
        item=prepared(c,claims)
        child,path,aid,f,v,ev=item
        original=snapshot(c,child,path)
        def deny(fn,code,version=v):
            before=snapshot(c,child,path)
            try:
                with a.transaction():
                    fn()
            except psycopg.Error as exc:
                check(exc.sqlstate==code,f"Expected {code}, got {exc.sqlstate}")
            else:
                raise AssertionError("Unexpected completion")
            check(a.info.transaction_status==psycopg.pq.TransactionStatus.IDLE,"Not rolled back")
            rid=report(b,uuid.uuid4(),code,"RETRY_COMPLETE",child,None,f,version)
            check(one(c,"select error_code,action_type from private.media_rejected_attempts where id=%s",(rid,))==(code,"RETRY_COMPLETE"),"Missing denial")
            check(snapshot(c,child,path)==before,"Rejected completion mutated state")
        deny(lambda:complete(a,item,claims,version=v-1),"PZ010",v-1)
        deny(lambda:complete(a,item,claims,evidence=uuid.uuid4()),"PZ012")
        deny(lambda:complete(a,item,{**claims,"aal":"aal1"}),"42501")
        print("V01 PASS: stale versions, mismatched evidence, MFA and independent denials")

        # A failed outer transaction must revert both grace deadlines and event.
        class RollbackFixture(Exception): pass
        try:
            with a.transaction():
                complete(a,item,claims)
                raise RollbackFixture()
        except RollbackFixture:
            pass
        check(snapshot(c,child,path)==original,"V02 rollback mismatch")
        print("V02 PASS: atomic rollback of grace, result and audit")

        # Actual competing completions wait on the key lock; only one commits.
        first,second=race(a,b,c,lambda x:complete(x,item,claims),lambda x:complete(x,item,claims,"SIM_INCONCLUSIVE"))
        check(first[0:2]==("QUARANTINED","SIM_CONFIRMED") and second[0]=="PZ012","V03 completion race")
        k=gate(c,path)
        check(k[0]=="CLOSED" and k[1]==original[1][1]+1 and k[2]==original[1][2] and k[3]==first[3],"V03 gate mismatch")
        check(one(c,"select %s >= %s + interval '24 hours'",(first[3],first[2]))[0] and first[3]>=original[1][3],"Grace shortened")
        check(first[4]==v+1 and first[5]==k[1] and events(c,child)==original[2]+1,"V03 version/event mismatch")
        check(one(c,"""select count(*) from private.media_operation_events where operation_id=%s
          and event_kind='REVERIFY_CONFIRMED' and retry_authorization_id=%s and retry_evidence_id=%s
          and retry_cleanup_after=%s and retry_result_gate_version=%s""",(child,aid,ev,k[3],k[1]))[0]==1,"Missing confirmed event")
        reject(lambda:begin(c,child,uuid.uuid4()),"PZ012")
        reject(lambda:c.execute("update private.media_operations set status='DELETING',state_version=state_version+1 where id=%s",(child,)),"PZ011")
        check(one(c,"select count(*) from storage.objects where name=%s and bucket_id='catalog-media'",(path,))[0]==1,"Storage metadata removed")
        print("V03 PASS: one completion, closed key, new grace and no deletion")

        item2=prepared(c,claims)
        ch2,pa2,au2,f2,v2,ev2=item2
        before=snapshot(c,ch2,pa2)
        result=wrapped(a,lambda:complete(a,item2,claims,"SIM_INCONCLUSIVE"))
        check(result[0:2]==("REVIEW_REQUIRED","SIM_INCONCLUSIVE") and result[3]==before[1][3],"V04 outcome")
        check(gate(c,pa2)==before[1] and events(c,ch2)==before[2]+1,"V04 changed gate")
        reject(lambda:wrapped(a,lambda:complete(a,item2,claims,version=result[4])),"PZ010")
        reject(lambda:wrapped(a,lambda:authorize(a,ch2,uuid.uuid4(),f2,result[4],ev2,claims)),"PZ010")
        print("V04 PASS: inconclusive frozen, no second authorization")

        item3=prepared(c,claims,False)
        reject(lambda:wrapped(a,lambda:complete(a,item3,claims)),"PZ010")
        print("V05 PASS: unconsumed authorization forbidden")

        item4=prepared(c,claims)
        ch4,pa4,au4,f4,v4,ev4=item4
        prod,actor,img=one(c,"select product_id,actor_id,image_id from private.media_operations where id=%s",(ch4,))
        before=snapshot(c,ch4,pa4)
        # Inconsistent reference and competing writer after consumption are
        # injected in owner rollback only; preflight must check again.
        for mode in ("REFERENCE","WRITER"):
            try:
                with a.transaction():
                    if mode=="REFERENCE":
                        a.execute("alter table public.product_images disable trigger h103_image_link_guard")
                        a.execute("insert into public.product_images(product_id,storage_path) values(%s,%s)",(prod,pa4))
                        a.execute("alter table public.product_images enable trigger h103_image_link_guard")
                    else:
                        a.execute("""insert into private.media_operations(principal_key,actor_id,idempotency_key,request_hash,
                          operation_type,status,product_id,image_id,target_path)
                          values(%s,%s,%s,%s,'unlink','REVIEW_REQUIRED',%s,%s,%s)""",
                          ("human:"+str(actor),actor,uuid.uuid4(),"d"*64,prod,img,f"products/{prod}/{uuid.uuid4()}.jpg"))
                    reject(lambda:wrapped(a,lambda:complete(a,item4,claims)),"PZ012")
                    raise RollbackFixture()
            except RollbackFixture:
                pass
            check(snapshot(c,ch4,pa4)==before,"Conflict fixture escaped")
        print("V06 PASS: fresh reference and product writer checks")
        for role in ("anon","authenticated","service_role","timeless_h102_worker","timeless_h103_reject_reporter"):
            check(not one(c,"select has_function_privilege(%s,'private.h103_complete_reverification(uuid,uuid,bigint,bigint,uuid,text)','EXECUTE')",(role,))[0],"Runtime grant")
        check(one(c,"select count(*) from pg_tables where schemaname='public'")[0]==10,"Public count changed")
        print("V07 PASS: ACL and unchanged public schema")


def after_restart():
    with connection() as c:
        rows=c.execute("""select m.status::text,m.retry_result,m.cleanup_after,k.gate,k.cleanup_after
          from private.media_operations m join private.media_keys k on k.storage_path=m.target_path and k.bucket_id='catalog-media'
          where m.retry_result is not null order by m.retry_result""").fetchall()
        check(len(rows)==2,"Missing durable results")
        check(all(r[3]=="CLOSED" and r[2]==r[4] for r in rows),"Gate/grace mismatch after restart")
        check({(r[0],r[1]) for r in rows}=={("QUARANTINED","SIM_CONFIRMED"),("REVIEW_REQUIRED","SIM_INCONCLUSIVE")},"Incorrect persisted result")
        check(one(c,"select count(*) from private.media_rejected_attempts where action_type in ('RETRY_AUTHORIZE','RETRY_CONSUME')")[0]==12,"12 adversarial reports missing")
        check(one(c,"select count(*) from private.media_rejected_attempts where action_type='RETRY_COMPLETE'")[0]==3,"Completion reports missing")
        print("V08 PASS: restart preserves outcomes, gates, deadlines and 15 retry-denial reports")


if __name__=="__main__":
    if sys.argv[1:]==["--after-restart"]:
        after_restart()
    elif not sys.argv[1:]:
        run()
    else:
        raise SystemExit("Unknown arguments")
