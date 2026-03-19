#!/usr/bin/env bash

export TF_VAR_jwt_secret=$(pass show "nutrits/staging/jwt-secret")
export TF_VAR_invite_code=$(pass show "nutrits/staging/invite-code")
