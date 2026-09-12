// Runs on https://x.com/login (or wherever it redirects). Signed-in users are bounced to /home with the app sidebar.
if (document.querySelector('[data-testid="AppTabBar_Profile_Link"], [data-testid="SideNav_AccountSwitcher_Button"], a[href="/compose/post"]')) return { state: 'signed_in' };
if (document.querySelector('input[autocomplete="username"], input[name="text"], [data-testid="loginButton"], a[href="/i/flow/login"], a[href="/login"]')) return { state: 'signed_out' };
if (/\bLog in\b/.test(document.body.innerText || '') && /\bSign up\b/i.test(document.body.innerText || '') && !document.querySelector('article')) return { state: 'signed_out' };
return { state: 'unknown' };
