import { TestBed } from '@angular/core/testing';
import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { ApiClient } from './api-client';

describe('ApiClient.patchSettings (#597)', () => {
  let api: ApiClient;
  let http: HttpTestingController;

  beforeEach(() => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    api = TestBed.inject(ApiClient);
    http = TestBed.inject(HttpTestingController);
  });

  afterEach(() => http.verify());

  it('sendet PATCH /settings mit genau dem übergebenen Teil-Body, ohne profileId', async () => {
    const done = api.patchSettings({ weeklyTargetHours: 30, effectiveDate: '2026-11-12' });
    const req = http.expectOne(r => r.url.endsWith('/api/settings'));
    expect(req.request.method).toBe('PATCH');
    expect(req.request.body).toEqual({ weeklyTargetHours: 30, effectiveDate: '2026-11-12' });
    expect(req.request.params.has('profileId')).toBe(false);
    req.flush({});
    await expect(done).resolves.toBeUndefined();
  });

  it('setzt profileId, falls angegeben', async () => {
    const done = api.patchSettings({ notifyBreaks: true }, 'p1');
    const req = http.expectOne(r => r.url.endsWith('/api/settings'));
    expect(req.request.params.get('profileId')).toBe('p1');
    expect(req.request.body).toEqual({ notifyBreaks: true });
    req.flush({});
    await done;
  });

  it('reicht "" für bundesland durch (löschen)', async () => {
    const done = api.patchSettings({ bundesland: '' });
    const req = http.expectOne(r => r.url.endsWith('/api/settings'));
    expect(req.request.body).toEqual({ bundesland: '' });
    req.flush({});
    await done;
  });

  it('wirft bei 400 (Problem Details)', async () => {
    const done = api.patchSettings({ weeklyTargetHours: 500 });
    http.expectOne(r => r.url.endsWith('/api/settings')).flush(
      { code: 'invalid_value', field: 'weeklyTargetHours' }, { status: 400, statusText: 'Bad Request' },
    );
    await expect(done).rejects.toMatchObject({ status: 400 });
  });
});
