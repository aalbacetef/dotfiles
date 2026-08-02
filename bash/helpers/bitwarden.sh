#!/usr/bin/env bash 


#################################
#
# Gets a folder ID based on name
#
#################################
bwf() {
  local name="$1"
  local found

  if test -z "$name"; then
    echo "no name provided"
    return 1
  fi

  found="$(bw list folders | jq -r ".[]|select(.name == \"$name\").id")"

  if test -z "$found"; then
    echo "not found"
    return 1
  fi

  echo "$found"
}

###################################
#
# Returns the names of bw folders
#
###################################
bw-folders() {
  bw list folders | jq -r '.[].name'
}

########################################################
#
# Add an attachment in the developer environment folder
#
########################################################
bw-add-env() {
  local name="$1"
  local filename="$2"

  if test -z "$name"; then
    echo "name is empty. Usage: bw-mk-env NAME FILENAME"
    return 1
  fi

  if test -z "$filename"; then
    echo "filename is empty. Usage: bw-mk-env NAME FILENAME"
    return 1
  fi

  local folderid
  folderid="$(bw list folders | jq -r '.[]|select(.name == "developer environment").id')"

  local itemid
  itemid=$(bwi "$name" "developer environment")

  if test -z "$itemid"; then
    itemid=$(bw-mk-note "$name" "developer environment")
  fi

  if ! test -z "$(bw get attachment "$filename" --itemid="$itemid" --raw)"; then
    echo "attachment already exists"
    return 1
  fi

  bw create attachment --file "$filename" --itemid "$itemid" | jq
}

########################################################
#
# Get an item matching NAME in the folder FOLDER
#
########################################################
bwi() {
  local name="$1"
  local folder="$2"

  if test -z "$name"; then
    echo "bwi NAME FOLDER:"
    echo "  find all items with name NAME in FOLDER"
    echo "error: NAME is empty"
    return 1
  fi

  if test -z "$folder"; then
    echo "bwi: find all items with name matching: NAME"
    echo "folder is empty"
    return 1
  fi

  local folderid
  local itemid

  folderid="$(bwf "$folder")"
  if test -z "$folderid"; then
    return 1
  fi

  itemid="$(bw list items --folderid="$folderid" | jq -r ".[]|select(.name == \"$name\").id")"

  if test -z "$itemid"; then
    return 1
  fi

  echo "$itemid"
}

bw-mk-note() {
  local name="$1"
  local folder="$2"

  if test -z "$name"; then
    echo "name is empty. Usage: bw-mk-note NAME FOLDER"
    return 1
  fi

  if test -z "$folder"; then
    echo "folder is empty. Usage: bw-mk-note NAME FOLDER"
    return 1
  fi

  local folderid

  folderid="$(bwf "$folder")"
  if test -z "$folderid"; then
    echo "folder doesn't exist"
    return 1
  fi

  itemid=$(bw get template item |
    jq '.login.urls = [] | .type = 2' |
    jq '.secureNote.type = 0' |
    jq ".name = \"$name\"" |
    jq ".folderId = \"$folderid\"" |
    bw encode |
    bw create item |
    jq -r '.id')

  echo "$itemid"
}

bw-list-folder() {
  set -euo pipefail

  local folder="$1"
  local folder_id

  folder_id=$(bwf "$folder")

  bw list items --folderid="$folder_id" | jq -r
}

bw-mk-secret() {
  # set -euo pipefail

  local name="$1"
  local secret="$2"

  local folder="secrets"
  # local folder_id="$(bwf "$folder" 2>/dev/null)"
  local folder_id=secretsid
  local template="$(bw get template item 2>/dev/null)"

  echo "name: $name"
  echo "folder_id: $folder_id"

  local item_data="$(
    echo "$template" |
      jq \
        -r \
        --arg item_name "$name" \
        --arg folderid "$folder_id" \
        --arg secret "$secret" \
        '
        .notes = "",
        .name = $item_name,
        .folderId = $folderid,
        .fields = [
          {
            "name": "secret",
            "value": $secret,
            "type": 0
          }
        ]
      '
  )"

  echo "$item_data"

  # echo "$item_data" | bw encode 2>/dev/null | bw create item 2>/dev/null
}

