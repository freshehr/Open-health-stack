{
  "realm": "idem-operators",
  "enabled": true,
  "displayName": "Idem",
  "displayNameHtml": "Idem",
  "sslRequired": "external",
  "registrationAllowed": false,
  "loginWithEmailAllowed": true,
  "duplicateEmailsAllowed": false,
  "resetPasswordAllowed": false,
  "editUsernameAllowed": false,
  "bruteForceProtected": true,
  "accessTokenLifespan": 900,
  "ssoSessionIdleTimeout": 1800,
  "ssoSessionMaxLifespan": 36000,
  "clients": [
    {
      "clientId": "idem-ui",
      "name": "IDEM Admin",
      "description": "Admin SPA served at /idem/ui/. Public client, Authorization Code + PKCE.",
      "enabled": true,
      "publicClient": true,
      "protocol": "openid-connect",
      "standardFlowEnabled": true,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "serviceAccountsEnabled": false,
      "rootUrl": "https://__DOMAIN__",
      "baseUrl": "/idem/ui/",
      "redirectUris": [
        "https://__DOMAIN__/idem/ui/",
        "https://__DOMAIN__/idem2/ui/"
      ],
      "webOrigins": [
        "https://__DOMAIN__"
      ],
      "attributes": {
        "pkce.code.challenge.method": "S256",
        "post.logout.redirect.uris": "https://__DOMAIN__/idem/ui/##https://__DOMAIN__/idem2/ui/"
      },
      "fullScopeAllowed": true,
      "defaultClientScopes": [
        "web-origins",
        "acr",
        "profile",
        "roles",
        "basic",
        "email"
      ],
      "optionalClientScopes": [
        "address",
        "phone",
        "offline_access",
        "microprofile-jwt"
      ]
    }
  ],
  "roles": {
    "client": {
      "idem-ui": [
        {
          "name": "idem-admin",
          "description": "Sees and can change every patient record in Idem.",
          "composite": false,
          "clientRole": true
        }
      ]
    }
  },
  "users": [
    {
      "username": "admin@idem",
      "email": "admin@idem",
      "emailVerified": true,
      "firstName": "Idem",
      "lastName": "Admin",
      "enabled": true,
      "credentials": [
        {
          "type": "password",
          "value": "__IDEM_ADMIN_PASSWORD__",
          "temporary": false
        }
      ],
      "clientRoles": {
        "idem-ui": [
          "idem-admin"
        ]
      }
    }
  ]
}
