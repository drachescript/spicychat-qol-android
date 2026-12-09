#!/usr/bin/env python3
"""Release receipt and faster notification rehearsal. No network write transport."""
import hashlib,json,re,statistics
from pathlib import Path
from review_baseline_refresh import validate
from verify_release_event import validate as validate_event
SCHEMA='android-review-handoff/v1'
def canonical(data):return json.dumps(data,sort_keys=True,separators=(',',':')).encode()
def digest(data):return hashlib.sha256(canonical(data)).hexdigest()
def handoff(event,release,resolved_sha):
    # Existing independent release event validator: no inferred stable version.
    validate_event(event,release,resolved_sha)
    return {'schema':SCHEMA,'event':event,'key':digest(event)}
def receive(message,release,resolved_sha,seen):
    if set(message)!={'schema','event','key'} or message['schema']!=SCHEMA:raise ValueError('Unknown handoff contract')
    expected=handoff(message['event'],release,resolved_sha)
    if expected!=message:raise ValueError('Handoff identity mismatch')
    if message['key'] in seen:return {'status':'duplicate','writeAllowed':False}
    # No approval or automatic active version registration.
    return {'status':'review-needed','eventKey':message['key'],'writeAllowed':False}
def route(*,publication_verified,credential_available):
    if not publication_verified:return {'route':'reject-unverified-publication','dispatch':False}
    if credential_available:return {'route':'proposed-scoped-actions-dispatch','dispatch':True,'requiresExplicitCredential':True}
    return {'route':'read-only-analysis-then-android-reconciliation','dispatch':False,'fallback':'daily-or-manual'}
def emit(receipt,run,jobs,release,tag_sha,update,provenance,previous=None):
    result=validate(receipt,run,jobs,release,tag_sha,update,provenance,previous)
    # Bound evidence to the receipt; producer must run in trusted release context.
    return {'schema':'android-reviewed-refresh-envelope/v1','receipt':receipt,'provenanceSha256':digest(provenance),'identitySha256':digest(receipt),'releaseRunId':run['id'],'releaseRunAttempt':run['run_attempt'],'decision':result,'productionWriteAllowed':False}
def accept(envelope,run,jobs,release,tag_sha,update,provenance,previous=None):
    rebuilt=emit(envelope['receipt'],run,jobs,release,tag_sha,update,provenance,previous)
    # Decision varies legitimately as current baseline changes; it is derived,
    # not an authority carried over from the release producer.
    keys={'schema','receipt','provenanceSha256','identitySha256','releaseRunId','releaseRunAttempt','decision','productionWriteAllowed'}
    if set(envelope)!=keys or any(envelope[k]!=rebuilt[k] for k in keys-{'decision'}):raise ValueError('Receipt evidence or run attempt mismatch')
    if envelope['decision'].get('runtimeApproved') is not False or envelope['decision'].get('productionWriteAllowed') is not False:raise ValueError('Unexpected approval')
    return rebuilt['decision']
def schedule_model():
    # Uniform arrival model, theoretical only; actual GitHub schedule queues vary.
    return [{'intervalHours':h,'checksPerDay':24//h,'meanWaitHours':h/2,'maxNominalWaitHours':h} for h in (24,12,6)]
