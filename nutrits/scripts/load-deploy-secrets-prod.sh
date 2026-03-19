#!/usr/bin/env bash

export TF_VAR_jwt_secret=$(pass show "nutrits/prod/jwt-secret")
export TF_VAR_invite_code=$(pass show "nutrits/prod/invite-code")
