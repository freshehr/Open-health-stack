{
  "realm": "unio-operators",
  "enabled": true,
  "displayName": "Unio",
  "displayNameHtml": "Unio",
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
      "clientId": "unio-ui",
      "name": "Unio Admin UI",
      "description": "Operator console SPA served at /unio/ui/. Public client, Authorization Code + PKCE.",
      "enabled": true,
      "publicClient": true,
      "protocol": "openid-connect",
      "standardFlowEnabled": true,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "serviceAccountsEnabled": false,
      "rootUrl": "https://__DOMAIN__",
      "baseUrl": "/unio/ui/",
      "redirectUris": [
        "https://__DOMAIN__/unio/ui/*"
      ],
      "webOrigins": [
        "https://__DOMAIN__"
      ],
      "attributes": {
        "pkce.code.challenge.method": "S256",
        "post.logout.redirect.uris": "https://__DOMAIN__/unio/ui/*"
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
    },
    {
      "clientId": "unio-registry",
      "name": "Registry loader",
      "description": "client_credentials service account that loads the CDR registry into Unio. Holds unio-admin.",
      "enabled": true,
      "protocol": "openid-connect",
      "publicClient": false,
      "clientAuthenticatorType": "client-secret",
      "secret": "__UNIO_REGISTRY_CLIENT_SECRET__",
      "serviceAccountsEnabled": true,
      "standardFlowEnabled": false,
      "implicitFlowEnabled": false,
      "directAccessGrantsEnabled": false,
      "fullScopeAllowed": true,
      "defaultClientScopes": [
        "roles",
        "basic",
        "profile"
      ]
    }
  ],
  "roles": {
    "client": {
      "unio-ui": [
        {
          "name": "unio-user",
          "description": "Read everything; run connection tests and probes.",
          "composite": false,
          "clientRole": true
        },
        {
          "name": "unio-admin",
          "description": "Everything unio-user can do, plus registry writes, exclude/include and import. Composite so nobody can hold admin without user.",
          "composite": true,
          "composites": {
            "client": {
              "unio-ui": [
                "unio-user"
              ]
            }
          },
          "clientRole": true
        }
      ]
    }
  },
  "users": [
    {
      "username": "admin@unio",
      "email": "admin@unio",
      "emailVerified": true,
      "firstName": "Unio",
      "lastName": "Admin",
      "enabled": true,
      "credentials": [
        {
          "type": "password",
          "value": "__UNIO_ADMIN_PASSWORD__",
          "temporary": false
        }
      ],
      "clientRoles": {
        "unio-ui": [
          "unio-admin"
        ]
      }
    },
    {
      "username": "service-account-unio-registry",
      "enabled": true,
      "serviceAccountClientId": "unio-registry",
      "clientRoles": {
        "unio-ui": [
          "unio-admin"
        ]
      }
    }
  ]
}
