"""A08-A10 + independent retry denial reports, disposable fixtures only.
No real credentials, external writer or Storage API. Inconsistent fixtures
are injected by owner in rolled-back transactions, never application paths.
"""
import json
import uuid
import psycopg
from h10_2_concurrency import connection, one, check, setup
from h10_3_storage_sim import state, gate, events, reject
from h10_3_retry_authorization import admin, review, authorize, consume, wrapped, snapshot
from h10_3_rejected_attempts import report


def run():
    with connection() as a, connection() as b, connection() as c:
        valid=admin(c)
        child,path=review(c)
        _,_,lease,version,_=state(c,child)
        aid,evidence=uuid.uuid4(),uuid.uuid4()
        product=one(c,"select product_id from private.media_operations where id=%s",(child,))[0]

        def auth(conn,claims=valid,fence=lease,rev=version):
            return authorize(conn,child,aid,fence,rev,evidence,claims)

        def deny_and_log(conn,fn,expected,action="RETRY_AUTHORIZE",fence=lease,rev=version):
            before=snapshot(c,child,path)
            correlation=uuid.uuid4()
            try:
                with conn.transaction():
                    fn()
            except psycopg.Error as exc:
                check(exc.sqlstate==expected,f"Expected {expected}, received {exc.sqlstate}")
            else:
                raise AssertionError("Unexpected authorization")
            check(conn.info.transaction_status==psycopg.pq.TransactionStatus.IDLE,"Original rollback not complete")
            rid=report(b,correlation,expected,action,child,None,fence,rev)
            check(one(c,"select error_code,action_type,operation_id,storage_path from private.media_rejected_attempts where id=%s",(rid,))==(expected,action,child,path),"Denial report mismatch")
            check(report(b,correlation,expected,action,child,None,fence,rev)==rid,"Denial replay duplicate")
            check(snapshot(c,child,path)==before,"Denial changed operation, gate or committed audit")
            return rid

        # A08: inject an impossible-through-normal-API reference with guard
        # disabled ONLY inside rollback. Metadata object already exists.
        class RollbackFixture(Exception): pass
        def inconsistent_fixture(inject):
            before=snapshot(c,child,path)
            try:
                with a.transaction():
                    inject(a)
                    # Nested transaction creates a savepoint to recover the
                    # actual expected error, not a failed outer transaction.
                    reject(lambda:wrapped(a,lambda:auth(a)),"PZ012")
                    raise RollbackFixture()
            except RollbackFixture:
                pass
            check(snapshot(c,child,path)==before,"Injected fixture escaped rollback")
            # The service can report the observed error after outer rollback.
            rid=report(b,uuid.uuid4(),"PZ012","RETRY_AUTHORIZE",child,None,lease,version)
            check(one(c,"select error_code from private.media_rejected_attempts where id=%s",(rid,))[0]=="PZ012","Missing report")
        # Discover actual trigger name rather than assuming design name.
        link_trigger=one(c,"select tgname from pg_trigger where tgrelid='public.product_images'::regclass and tgfoid='private.h103_guard_image()'::regprocedure and (tgtype & 4)=4")[0]
        def linked(x):
            from psycopg import sql
            x.execute(sql.SQL("alter table public.product_images disable trigger {}").format(sql.Identifier(link_trigger)))
            x.execute("insert into public.product_images(product_id,storage_path) values(%s,%s)",(product,path))
            x.execute(sql.SQL("alter table public.product_images enable trigger {}").format(sql.Identifier(link_trigger)))
        inconsistent_fixture(linked)
        check(one(c,"select count(*) from public.product_images where storage_path=%s",(path,))[0]==0,"Reference fixture escaped")
        print("A08 PASS: inconsistent hidden/draft reference blocks authorization")

        # A09: missing or reopened key, both forbidden in normal operations.
        guard_trigger=one(c,"select tgname from pg_trigger where tgrelid='private.media_keys'::regclass and tgfoid='private.h103_guard_key()'::regprocedure and (tgtype & 16)=16")[0]
        def bad_gate(x,missing):
            from psycopg import sql
            x.execute(sql.SQL("alter table private.media_keys disable trigger {}").format(sql.Identifier(guard_trigger)))
            if missing:
                x.execute("delete from private.media_keys where storage_path=%s",(path,))
            else:
                x.execute("update private.media_keys set gate='OPEN',closed_at=null,cleanup_after=null,simulated_drain_at=null where storage_path=%s",(path,))
            x.execute(sql.SQL("alter table private.media_keys enable trigger {}").format(sql.Identifier(guard_trigger)))
        inconsistent_fixture(lambda x:bad_gate(x,False))
        inconsistent_fixture(lambda x:bad_gate(x,True))
        print("A09 PASS: open and missing gate")

        # A10: pending / unresolved writer on same product but different key;
        # also exercise same resource via an unlink intent. Fixtures roll back.
        actor=one(c,"select actor_id from private.media_operations where id=%s",(child,))[0]
        image=one(c,"select image_id from private.media_operations where id=%s",(child,))[0]
        def writer(x,status,same_path,active):
            target=path if same_path else f"products/{product}/{uuid.uuid4()}.jpg"
            x.execute("""insert into private.media_operations(principal_key,actor_id,idempotency_key,
              request_hash,operation_type,status,product_id,image_id,target_path,lease_owner,lease_expires_at)
              values(%s,%s,%s,%s,'unlink',%s,%s,%s,%s,%s,
              case when %s then clock_timestamp()+interval '1 minute' else null end)""",
              ("human:"+str(actor),actor,uuid.uuid4(),"c"*64,status,product,image,target,uuid.uuid4() if active else None,active))
        inconsistent_fixture(lambda x:writer(x,"PENDING",True,True))
        inconsistent_fixture(lambda x:writer(x,"PENDING",False,False))
        inconsistent_fixture(lambda x:writer(x,"REVIEW_REQUIRED",False,False))
        print("A10 PASS: live lease, pending and uncertain same-product writer")

        _,editor=setup(c)
        deny_and_log(a,lambda:auth(a,json.loads(editor)),"42501")
        deny_and_log(a,lambda:auth(a,{**valid,"aal":"aal1"}),"42501")
        deny_and_log(a,lambda:auth(a,{**valid,"session_id":str(uuid.uuid4())}),"42501")
        deny_and_log(a,lambda:auth(a,fence=lease+1),"PZ010",fence=lease+1)
        deny_and_log(a,lambda:auth(a,rev=version+1),"PZ010",rev=version+1)
        result=wrapped(a,lambda:auth(a))
        consumed=wrapped(a,lambda:consume(a,child,aid,lease,result[3],valid))
        deny_and_log(a,lambda:consume(a,child,aid,lease,consumed[1],valid),"PZ010","RETRY_CONSUME",lease,consumed[1])
        check(state(c,child)[0]=="REVIEW_REQUIRED" and gate(c,path)[0]=="CLOSED","Review reopened")
        check(one(c,"select count(*) from private.media_rejected_attempts where operation_id=%s and action_type in ('RETRY_AUTHORIZE','RETRY_CONSUME')",(child,))[0]==12,"Unexpected denial count")
        print("A_REJECTION_AUDIT PASS: 12 independent controlled denials; no committed false transition")


if __name__=="__main__":
    run()
