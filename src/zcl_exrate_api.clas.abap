"===============================================================================
" CLASS: ZCL_EXRATE_API
" Description: Exchange Rate API Integration Class (FIXED)
" Purpose: Fetch exchange rates from external API and store in database
"===============================================================================

CLASS zcl_exrate_api DEFINITION
  PUBLIC
  FINAL
  CREATE PUBLIC.

  PUBLIC SECTION.
    TYPES: BEGIN OF ty_rate,
             base_curr   TYPE string,
             target_curr TYPE string,
             rate        TYPE decfloat34,
             rate_date   TYPE datum,
           END OF ty_rate.

    TYPES: ty_rates_table TYPE STANDARD TABLE OF ty_rate WITH DEFAULT KEY.

    METHODS fetch_and_store_rates
      IMPORTING
        iv_base_currency   TYPE string DEFAULT 'USD'
        iv_use_destination TYPE abap_bool DEFAULT abap_true
      EXPORTING
        et_rates           TYPE ty_rates_table
      RAISING
        cx_http_dest_provider_error
        cx_web_http_client_error.

  PRIVATE SECTION.
    METHODS create_http_client
      IMPORTING
        iv_use_destination TYPE abap_bool
      RETURNING
        VALUE(ro_client)   TYPE REF TO if_web_http_client
      RAISING
        cx_http_dest_provider_error.

    METHODS parse_and_store_rates
      IMPORTING
        iv_json          TYPE string
        iv_base_currency TYPE string
      EXPORTING
        et_rates         TYPE ty_rates_table
      RAISING
        cx_root.
ENDCLASS.



CLASS zcl_exrate_api IMPLEMENTATION.

  METHOD fetch_and_store_rates.

    DATA(lo_client) = create_http_client( iv_use_destination ).
    DATA(lo_request) = lo_client->get_http_request( ).

    lo_request->set_uri_path(
      EXPORTING
        i_uri_path = |/v6/fb41f2618c9a7e12cba7b0de/latest/{ iv_base_currency }|
    ).

    DATA(lo_response) = lo_client->execute( if_web_http_client=>get ).
    DATA(lv_status) = lo_response->get_status( ).

    IF lv_status-code <> 200.
      RAISE EXCEPTION TYPE cx_web_http_client_error.
    ENDIF.

    DATA(lv_json) = lo_response->get_text( ).

    " Debug: Check JSON content
    IF lv_json IS INITIAL OR strlen( lv_json ) < 50.
      RAISE EXCEPTION TYPE cx_web_http_client_error.
    ENDIF.

    parse_and_store_rates(
      EXPORTING
        iv_json          = lv_json
        iv_base_currency = iv_base_currency
      IMPORTING
        et_rates         = et_rates
    ).

  ENDMETHOD.


  METHOD create_http_client.

    DATA lo_destination TYPE REF TO if_http_destination.

    IF iv_use_destination = abap_true.
      TRY.
          lo_destination = cl_http_destination_provider=>create_by_cloud_destination(
            i_name = 'EXCHANGE_RATE_API'
          ).
        CATCH cx_http_dest_provider_error.
          lo_destination = cl_http_destination_provider=>create_by_url(
            i_url = 'https://v6.exchangerate-api.com'
          ).
      ENDTRY.
    ELSE.
      lo_destination = cl_http_destination_provider=>create_by_url(
        i_url = 'https://v6.exchangerate-api.com'
      ).
    ENDIF.

    ro_client = cl_web_http_client_manager=>create_by_http_destination(
      i_destination = lo_destination
    ).

  ENDMETHOD.


  METHOD parse_and_store_rates.

    " Define structure matching the API response
    TYPES: BEGIN OF ty_api_response,
             result            TYPE string,
             documentation     TYPE string,
             terms_of_use      TYPE string,
             time_last_update_unix TYPE int8,
             time_last_update_utc  TYPE string,
             time_next_update_unix TYPE int8,
             time_next_update_utc  TYPE string,
             base_code         TYPE string,
             conversion_rates  TYPE REF TO data,
           END OF ty_api_response.

    DATA: ls_response TYPE ty_api_response.

    " Parse JSON into structured format
    TRY.
        /ui2/cl_json=>deserialize(
          EXPORTING
            json        = iv_json
            pretty_name = /ui2/cl_json=>pretty_mode-camel_case
          CHANGING
            data        = ls_response
        ).
      CATCH cx_root INTO DATA(lx_json).
        " If camel_case fails, try with underscores
        TRY.
            /ui2/cl_json=>deserialize(
              EXPORTING
                json        = iv_json
                pretty_name = /ui2/cl_json=>pretty_mode-low_case
              CHANGING
                data        = ls_response
            ).
          CATCH cx_root.
            RETURN.
        ENDTRY.
    ENDTRY.

    " Check if conversion_rates is assigned
    IF ls_response-conversion_rates IS NOT BOUND.
      RETURN.
    ENDIF.

    FIELD-SYMBOLS: <fs_rates> TYPE any,
                   <fs_value> TYPE any.

    ASSIGN ls_response-conversion_rates->* TO <fs_rates>.
    IF <fs_rates> IS NOT ASSIGNED.
      RETURN.
    ENDIF.

    " Get structure components
    DATA: lo_type_descr   TYPE REF TO cl_abap_typedescr,
          lo_struct_descr TYPE REF TO cl_abap_structdescr,
          lt_components   TYPE abap_component_tab.

    lo_type_descr = cl_abap_typedescr=>describe_by_data( <fs_rates> ).

    IF lo_type_descr->kind <> cl_abap_typedescr=>kind_struct.
      RETURN.
    ENDIF.

    TRY.
        lo_struct_descr ?= lo_type_descr.
        lt_components = lo_struct_descr->get_components( ).
      CATCH cx_sy_move_cast_error.
        RETURN.
    ENDTRY.

    " Process each exchange rate
    DATA(lv_date) = sy-datum.
    DATA(lv_time) = sy-uzeit.
    DATA: lt_db TYPE TABLE OF zex_rate.

    LOOP AT lt_components ASSIGNING FIELD-SYMBOL(<comp>).
      ASSIGN COMPONENT <comp>-name OF STRUCTURE <fs_rates> TO <fs_value>.

      IF <fs_value> IS ASSIGNED.
        DATA(lv_curr) = to_upper( <comp>-name ).

        " Convert value to decimal - handle both direct values and references
        DATA: lv_rate_val TYPE decfloat34,
              lr_value    TYPE REF TO data.

        FIELD-SYMBOLS: <fs_actual_value> TYPE any.

        TRY.
            " Check if it's a reference
            DATA(lo_descr) = cl_abap_typedescr=>describe_by_data( <fs_value> ).

            IF lo_descr->kind = cl_abap_typedescr=>kind_ref.
              " It's a reference, dereference it
              lr_value ?= <fs_value>.
              ASSIGN lr_value->* TO <fs_actual_value>.
              IF <fs_actual_value> IS ASSIGNED.
                lv_rate_val = <fs_actual_value>.
              ENDIF.
            ELSE.
              " Direct value
              lv_rate_val = <fs_value>.
            ENDIF.
          CATCH cx_root.
            lv_rate_val = 0.
        ENDTRY.

        IF lv_rate_val > 0.
          " Filter for specific currencies: INR (Indian Rupee), IQD (Iraqi Dinar), QAR (Qatari Riyal)
          IF lv_curr = 'INR' OR lv_curr = 'IQD' OR lv_curr = 'QAR'.
            " Add to export table
            APPEND VALUE #(
              base_curr   = iv_base_currency
              target_curr = lv_curr
              rate        = lv_rate_val
              rate_date   = lv_date
            ) TO et_rates.

            " Add to database table
            APPEND VALUE #(
              mandt       = sy-mandt
              base_curr   = iv_base_currency
              target_curr = lv_curr
              rate        = lv_rate_val
              rate_date   = lv_date
              rate_time   = lv_time
            ) TO lt_db.
          ENDIF.
        ENDIF.

        UNASSIGN <fs_value>.
      ENDIF.
    ENDLOOP.

    " Insert into database
    IF lt_db IS NOT INITIAL.
      MODIFY zex_rate FROM TABLE @lt_db.
      COMMIT WORK.
    ENDIF.

  ENDMETHOD.

ENDCLASS.
